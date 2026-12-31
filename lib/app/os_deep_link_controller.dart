//
//  os_deep_link_controller.dart
//
//  Receives OS-level Telegram links (tg://..., https://t.me/...) via app_links
//  and dispatches them through the in-app link handler once the UI is ready.
//  Theme links share the queue and use ThemeLinkController for preview.
//

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../auth/auth_manager.dart';
import '../chat/link_handler.dart';
import '../chat/telegram_link_parser.dart';
import '../chat/telegram_post_link.dart';
import '../community_passport/badge_link.dart';
import '../community_passport/badge_market_value.dart' show marketReturnId;
import '../community_passport/community_badge_models.dart'
    show badgeTestnetOrigin, badgeMarketEnabled;
import '../community_passport/community_passport_views.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../platform/desktop_window.dart';
import '../resource/resource_controller.dart';
import '../settings/app_lock_controller.dart';
import '../settings/proxy_config.dart';
import '../theme/theme_pack.dart';
import 'app_navigator.dart';
import 'navo_router.dart';
import 'pending_link_store.dart';
import 'theme_link_controller.dart';

class OsDeepLinkController extends ChangeNotifier {
  OsDeepLinkController({this.store, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static final OsDeepLinkController shared = OsDeepLinkController();
  final DateTime Function() _clock;
  PendingLinkStore? store;
  final _pending = <PendingLink>[];
  static const _maxQueue = 5;
  static const _lifetime = Duration(minutes: 15);
  StreamSubscription<Uri>? _sub;
  Timer? _expiry;
  int _slot = 0;
  bool _restoring = false;
  bool _disposed = false;
  final _removedSlots = <int>{};
  bool _retryRead = false;
  Future<void> _writes = Future.value();

  int get _now => _clock().millisecondsSinceEpoch;
  bool _valid(PendingLink item) {
    final age = _now - item.received;
    return !_removedSlots.contains(item.slot) &&
        age >= 0 &&
        age < _lifetime.inMilliseconds;
  }

  List<String> get pendingUrls => [
    for (final item in _pending)
      if (item.slot == _slot && _valid(item)) item.url,
  ];

  void activate(int slot) {
    if (_slot == slot) return;
    _slot = slot;
    notifyListeners();
  }

  void clearSlot(int slot) {
    _removedSlots.add(slot);
    _pending.removeWhere((item) => item.slot == slot);
    _changed();
  }

  void start() {
    if (_sub != null) return;
    _sub = AppLinks().uriLinkStream.listen(
      (uri) => handleUrl(uri.toString()),
      onError: (_) {},
    );
    unawaited(restore());
  }

  Future<void> restore() async {
    final storage = store;
    if (storage == null || _restoring) return;
    _restoring = true;
    List<PendingLink> saved;
    try {
      saved = await storage.load();
    } catch (_) {
      // A locked vault may become available on the next foreground transition.
      // Never overwrite unread records with a partial in-memory queue.
      _restoring = false;
      _retryRead = true;
      _changed();
      return;
    }
    if (_disposed) return;
    _restoring = false;
    _retryRead = false;
    final live = _pending.toList();
    _pending.clear();
    for (final item in saved) {
      if (_valid(item) && _accepted(item.url)) _insert(item);
    }
    for (final item in live) {
      _insert(item);
    }
    if (saved.isNotEmpty || live.isNotEmpty) _changed();
  }

  void retryIfNeeded() {
    if (_retryRead) unawaited(restore());
  }

  bool _accepted(String url) {
    try {
      return _isTelegramUrl(url) || ThemePack.tryParseLink(url) != null;
    } catch (_) {
      return false;
    }
  }

  void handleUrl(String url) {
    if (!_accepted(url)) return;
    final item = (slot: _slot, received: _now, url: url);
    _insert(item);
    unawaited(DesktopWindow.activateWindow());
    _changed();
  }

  void _insert(PendingLink item) {
    _pending.removeWhere((old) => old.slot == item.slot && old.url == item.url);
    final sameSlot = _pending.where((old) => old.slot == item.slot);
    if (sameSlot.length >= _maxQueue) _pending.remove(sameSlot.first);
    _pending.add(item);
  }

  void _changed() {
    if (_restoring || _disposed) return;
    _expiry?.cancel();
    _pending.removeWhere((item) => !_valid(item));
    final storage = store;
    if (storage != null && !_retryRead) {
      final snapshot = _pending.toList();
      _writes = _writes
          .then((_) async {
            try {
              await storage.save(snapshot);
            } catch (_) {
              // A stale snapshot must not replay a link after a failed removal.
              await storage.invalidate();
            }
          })
          .catchError((_) {});
    }
    if (storage != null && _pending.isNotEmpty) {
      final oldest = _pending
          .map((item) => item.received)
          .reduce((a, b) => a < b ? a : b);
      _expiry = Timer(
        Duration(milliseconds: oldest + _lifetime.inMilliseconds - _now),
        _changed,
      );
    }
    notifyListeners();
  }

  Future<void> get flushed => _writes;

  static bool _isPassportLink(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.scheme == 'navo' &&
        uri.host == 'passport' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        (uri.path.isEmpty || uri.path == '/') &&
        ((badgeMarketEnabled && marketReturnId(url) != null) ||
            (uri.queryParameters['token']?.trim().isNotEmpty ?? false) ||
            (badgeTestnetOrigin != null &&
                isTransferId(uri.queryParameters['transfer'])));
  }

  static bool _isOpenLink(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.scheme == 'navo' &&
        uri.host == 'open' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort;
  }

  static bool _isTelegramUrl(String url) {
    if (_isPassportLink(url) || _isOpenLink(url)) return true;
    return TelegramLinkParser.isTelegramLink(url);
  }

  PendingLink? _take({required bool prelogin}) {
    if (_restoring) return null;
    final index = _pending.indexWhere(
      (item) =>
          item.slot == _slot &&
          _valid(item) &&
          (!prelogin ||
              ProxyConfig.fromTelegramUrl(item.url)?.isWebProxy == true),
    );
    if (index < 0) return null;
    final item = _pending.removeAt(index);
    _changed();
    return item;
  }

  String? consumeNext({bool prelogin = false}) =>
      _take(prelogin: prelogin)?.url;

  void _restoreFront(PendingLink item) {
    if (!_valid(item) ||
        _pending.any((old) => old.slot == item.slot && old.url == item.url)) {
      return;
    }
    final sameSlot = _pending.where((old) => old.slot == item.slot);
    if (sameSlot.length >= _maxQueue) return;
    _pending.insert(0, item);
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }
}

/// Only consume URLs in a foreground frame with the destination router mounted.
class OsDeepLinkHost extends StatefulWidget {
  const OsDeepLinkHost({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  State<OsDeepLinkHost> createState() => _OsDeepLinkHostState();
}

class _OsDeepLinkHostState extends State<OsDeepLinkHost>
    with WidgetsBindingObserver {
  late final OsDeepLinkController _links;
  late final ThemeLinkController _themes;
  late final AuthManager _auth;
  late final AppLockController _lock;
  bool _scheduled = false;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    _links = context.read<OsDeepLinkController>()..addListener(_schedule);
    _themes = context.read<ThemeLinkController>()..addListener(_schedule);
    _auth = context.read<AuthManager>()..addListener(_schedule);
    _lock = context.read<AppLockController>()..addListener(_schedule);
    widget.router.routerDelegate.addListener(_schedule);
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didUpdateWidget(OsDeepLinkHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router == widget.router) return;
    oldWidget.router.routerDelegate.removeListener(_schedule);
    widget.router.routerDelegate.addListener(_schedule);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _links.retryIfNeeded();
      _schedule();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.router.routerDelegate.removeListener(_schedule);
    _links.removeListener(_schedule);
    _themes.removeListener(_schedule);
    _auth.removeListener(_schedule);
    _lock.removeListener(_schedule);
    super.dispose();
  }

  void _schedule() {
    if (!mounted || _scheduled || _resolving || _themes.isPresenting) return;
    if (_links.pendingUrls.isEmpty && _themes.pending == null) return;
    final binding = WidgetsBinding.instance;
    _scheduled = true;
    binding.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _drain();
    });
    // A browser intent can arrive while the foreground UI is otherwise idle.
    binding.ensureVisualUpdate();
  }

  bool get _canPresent {
    final state = WidgetsBinding.instance.lifecycleState;
    return (state == null || state == AppLifecycleState.resumed) &&
        !_lock.locked &&
        !_lock.decoyMode;
  }

  void _drain() {
    if (!_canPresent) return;
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted || GoRouter.maybeOf(ctx) != widget.router) {
      return;
    }
    final route = widget.router.routerDelegate.currentConfiguration;
    if (route.isError || route.isEmpty) return;
    final ready = _auth.step is AuthReady;
    final path = route.uri.path;
    if (ready && !path.startsWith('/app/')) return;
    if (!ready && path != '/login' && !path.startsWith('/login/')) return;
    if (ready && _themes.pending != null) {
      unawaited(_reportErrors(ctx, _themes.presentPending(ctx)));
      return;
    }
    final session = NavoRouter.activeSession;
    if (session != null && session.accountSlot != _links._slot) return;
    _resolving = true;
    final item = _links._take(prelogin: !ready);
    if (item == null) {
      _resolving = false;
      return;
    }
    unawaited(
      _reportErrors(ctx, _deliver(ctx, item, ready)).whenComplete(() {
        _resolving = false;
        _schedule();
      }),
    );
  }

  Future<void> _deliver(
    BuildContext context,
    PendingLink item,
    bool ready,
  ) async {
    // Commit dequeue before handing potentially state-changing links to TDLib.
    await _links.flushed;
    if (!mounted ||
        !context.mounted ||
        !_canPresent ||
        item.slot != _links._slot ||
        ready != (_auth.step is AuthReady) ||
        GoRouter.maybeOf(context) != widget.router) {
      _links._restoreFront(item);
      return;
    }
    if (!_links._valid(item)) return;
    if (ThemePack.tryParseLink(item.url) != null) {
      _themes.handleUrl(item.url);
      await _themes.presentPending(context);
      return;
    }
    await _dispatchUrl(context, item);
  }

  Future<void> _reportErrors(BuildContext context, Future<void> task) async {
    try {
      await task;
    } catch (_) {
      if (context.mounted) _reportFailure(context);
    }
  }

  void _reportFailure(BuildContext context) {
    if (context.mounted && _canPresent) {
      showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
    }
  }

  Future<void> _dispatchUrl(BuildContext context, PendingLink item) async {
    final url = item.url;
    if (OsDeepLinkController._isPassportLink(url)) {
      return _openCommunityPassport(context, url);
    }
    if (OsDeepLinkController._isOpenLink(url)) {
      return _openResourceEntry(context, item);
    }
    return _openTelegram(context, url);
  }

  Future<void> _openTelegram(BuildContext context, String url) async {
    final target = TelegramLinkParser.parse(url);
    final opening = _reportErrors(
      context,
      openLink(context, url, origin: TelegramLinkOrigin.externalOs),
    );
    // A second open invalidates the first TDLib lookup. Wait for chat and post
    // resolution, but let a dialog or a pushed page own its own lifetime.
    if (target != null &&
        (target.isSimplePublicUsername ||
            target.isUser ||
            target.channelId != null ||
            TelegramPostLink.parse(url) != null)) {
      await opening;
    } else {
      unawaited(opening);
    }
  }

  Future<void> _openCommunityPassport(BuildContext context, String url) {
    final listing = marketReturnId(url);
    if (listing != null && badgeMarketEnabled) {
      unawaited(returnToBadgeMarket(context, listing));
      return Future<void>.value();
    }
    final transfer = Uri.tryParse(url)?.queryParameters['transfer'];
    if (badgeTestnetOrigin != null && isTransferId(transfer)) {
      unawaited(openBadgeTransfers(context, focus: transfer));
      return Future<void>.value();
    }
    final token = Uri.tryParse(url)?.queryParameters['token']?.trim() ?? '';
    if (token.isEmpty || !context.mounted) return Future<void>.value();
    final proof = BadgeLink.appProof(Uri.parse(url));
    if (proof != null) {
      NavoRouter.openPage(
        context,
        CommunityBadgeWearDetailView.proof(token: proof),
      );
      return Future<void>.value();
    }
    NavoRouter.openPage(context, CommunityBadgeClaimView(token: token));
    return Future<void>.value();
  }

  /// Resolves `navo://open?entry=<slug>` to the resource chat and opens it.
  Future<void> _openResourceEntry(
    BuildContext context,
    PendingLink item,
  ) async {
    final url = item.url;
    final params = Uri.tryParse(url)?.queryParameters;
    final path = params?['path'];
    if (path != null) {
      final target =
          'https://navo.social/${path.trim().replaceFirst(RegExp(r'^/+'), '')}';
      if (!TelegramLinkParser.isTelegramLink(target)) {
        _reportFailure(context);
        return;
      }
      await _openTelegram(context, target);
      return;
    }
    final slug = params?['entry']?.trim() ?? '';
    if (slug.isEmpty) {
      _reportFailure(context);
      return;
    }
    // Resolve only the requested entry, without loading the plaza catalog.
    await ResourceController.shared.ensureIdentityLoaded();
    if (!context.mounted) return;
    final entry = await ResourceController.shared.resolveEntryBySlug(slug);
    if (!context.mounted) return;
    if (!_canPresent || _auth.step is! AuthReady || item.slot != _links._slot) {
      // The lookup was read-only. Retry after resume or unlock, before
      // attempting any navigation or sending a bot start parameter.
      _links._restoreFront(item);
      return;
    }
    if (entry != null) {
      final link = entry.shareLink;
      if (link != null) {
        await _openTelegram(context, link.url);
        return;
      }
      final chatId = entry.chatId;
      if (chatId != null && chatId != 0) {
        NavoRouter.openChatGlobally(
          NavoChatTarget(chatId: chatId, title: entry.title),
        );
        return;
      }
    }
    // Only a real public username can be used as a catalog fallback.
    final target = 'https://navo.social/$slug';
    if (!RegExp(r'^\d+$').hasMatch(slug) &&
        TelegramLinkParser.parse(target)?.isSimplePublicUsername == true) {
      await _openTelegram(context, target);
    } else {
      _reportFailure(context);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
