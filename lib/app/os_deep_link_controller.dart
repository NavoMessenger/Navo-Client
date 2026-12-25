//
//  os_deep_link_controller.dart
//
//  Receives OS-level Telegram links (tg://..., https://t.me/...) via app_links
//  and dispatches them through the in-app link handler once the UI is ready.
//  Theme links (navo://theme / navo.im/theme) keep flowing through
//  ThemeLinkController and are ignored here.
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
import 'theme_link_controller.dart';

class OsDeepLinkController extends ChangeNotifier {
  OsDeepLinkController._();

  static final OsDeepLinkController shared = OsDeepLinkController._();

  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _sub;
  final List<String> _pending = [];
  var _started = false;

  static const _maxQueue = 5;

  List<String> get pendingUrls => List.unmodifiable(_pending);

  /// The stream replays launch URIs before delivering subsequent links.
  void start() {
    if (_started) return;
    _started = true;
    _sub = _appLinks.uriLinkStream.listen(_handleUri, onError: (_) {});
  }

  void _handleUri(Uri uri) => handleUrl(uri.toString());

  /// Also accept a raw URL string (tests / manual injection).
  void handleUrl(String url) {
    if (!_isTelegramUrl(url)) return;
    if (_pending.contains(url)) return;
    if (_pending.length >= _maxQueue) _pending.removeAt(0);
    _pending.add(url);
    // The URL usually arrives while the app is in the background — raise the
    // window immediately so the open feels instant.
    unawaited(DesktopWindow.activateWindow());
    notifyListeners();
  }

  static bool _isPassportLink(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.scheme == 'navo' &&
        uri.host == 'passport' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        (uri.path.isEmpty || uri.path == '/') &&
        (uri.queryParameters['token']?.trim().isNotEmpty ?? false);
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
    // Theme links are owned by ThemeLinkController; do not double-handle.
    if (ThemePack.tryParseLink(url) != null) return false;
    if (_isPassportLink(url) || _isOpenLink(url)) return true;
    return TelegramLinkParser.isTelegramLink(url);
  }

  String? consumeNext({bool prelogin = false}) {
    if (_pending.isEmpty) return null;
    if (!prelogin) return _pending.removeAt(0);
    // A proxy may be needed to sign in. Leave ordinary URLs in FIFO order.
    final index = _pending.indexWhere(
      (url) => ProxyConfig.fromTelegramUrl(url)?.isWebProxy == true,
    );
    return index < 0 ? null : _pending.removeAt(index);
  }

  @override
  void dispose() {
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
    if (state == AppLifecycleState.resumed) _schedule();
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
    if (_links._pending.isEmpty && _themes.pending == null) return;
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
    final url = _links.consumeNext(prelogin: !ready);
    if (url == null) return;
    _resolving = true;
    unawaited(
      _reportErrors(ctx, _dispatchUrl(ctx, url)).whenComplete(() {
        _resolving = false;
        _schedule();
      }),
    );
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

  Future<void> _dispatchUrl(BuildContext context, String url) async {
    if (OsDeepLinkController._isPassportLink(url)) {
      return _openCommunityPassport(context, url);
    }
    if (OsDeepLinkController._isOpenLink(url)) {
      return _openResourceEntry(context, url);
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
    final token = Uri.tryParse(url)?.queryParameters['token']?.trim() ?? '';
    if (token.isEmpty || !context.mounted) return Future<void>.value();
    NavoRouter.openPage(context, CommunityBadgeClaimView(token: token));
    return Future<void>.value();
  }

  /// Resolves `navo://open?entry=<slug>` to the resource chat and opens it.
  Future<void> _openResourceEntry(BuildContext context, String url) async {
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
    if (!_canPresent || _auth.step is! AuthReady) {
      // The lookup was read-only. Retry after resume or unlock, before
      // attempting any navigation or sending a bot start parameter.
      if (!_links._pending.contains(url)) _links._pending.insert(0, url);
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
