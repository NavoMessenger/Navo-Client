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
import 'package:provider/provider.dart';

import '../auth/auth_manager.dart';
import '../chat/link_handler.dart';
import '../chat/telegram_link_parser.dart';
import '../community_passport/community_passport_views.dart';
import '../platform/desktop_window.dart';
import '../resource/resource_controller.dart';
import '../settings/app_lock_controller.dart';
import '../settings/proxy_config.dart';
import '../theme/theme_pack.dart';
import 'app_navigator.dart';
import 'navo_router.dart';

class OsDeepLinkController extends ChangeNotifier {
  OsDeepLinkController._();

  static final OsDeepLinkController shared = OsDeepLinkController._();

  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _sub;
  final List<String> _pending = [];
  var _started = false;

  static const _maxQueue = 5;

  List<String> get pendingUrls => List.unmodifiable(_pending);

  /// Begin listening for cold-start and warm-start URIs.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      final initial = await _appLinks.getInitialLink();
      if (initial != null) _handleUri(initial);
    } catch (_) {
      // Plugin unavailable on unsupported platforms — ignore.
    }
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
    if (url.toLowerCase().startsWith('navo://passport')) return true;
    if (_isOpenLink(url)) return true;
    return TelegramLinkParser.isTelegramLink(url);
  }

  String? consumeNext() {
    if (_pending.isEmpty) return null;
    return _pending.removeAt(0);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }
}

/// Drains queued OS Telegram links once the app is unlocked and ready.
class OsDeepLinkHost extends StatefulWidget {
  const OsDeepLinkHost({super.key, required this.child});

  final Widget child;

  @override
  State<OsDeepLinkHost> createState() => _OsDeepLinkHostState();
}

class _OsDeepLinkHostState extends State<OsDeepLinkHost> {
  OsDeepLinkController? _links;
  AuthManager? _auth;
  AppLockController? _lock;
  var _draining = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final links = context.read<OsDeepLinkController>();
    final auth = context.read<AuthManager>();
    final lock = context.read<AppLockController>();
    if (!identical(_links, links)) {
      _links?.removeListener(_drain);
      _links = links..addListener(_drain);
    }
    if (!identical(_auth, auth)) {
      _auth?.removeListener(_drain);
      _auth = auth..addListener(_drain);
    }
    if (!identical(_lock, lock)) {
      _lock?.removeListener(_drain);
      _lock = lock..addListener(_drain);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
  }

  @override
  void dispose() {
    _links?.removeListener(_drain);
    _auth?.removeListener(_drain);
    _lock?.removeListener(_drain);
    super.dispose();
  }

  void _drain() {
    if (!mounted || _draining) return;
    final links = _links;
    if (links == null || links.pendingUrls.isEmpty) return;
    final preloginWebProxy =
        ProxyConfig.fromTelegramUrl(links.pendingUrls.first)?.isWebProxy ==
        true;
    if (_auth?.step is! AuthReady && !preloginWebProxy) return;
    final lock = _lock;
    if (lock != null && lock.enabled && lock.locked) return;
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;

    final url = links.consumeNext();
    if (url == null) return;
    _draining = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        final c = appNavigatorKey.currentContext;
        if (c != null && c.mounted) {
          // Link handlers can intentionally return a Future that lives until
          // the opened page/dialog is closed. A split-pane selection can
          // replace that page without popping it, so awaiting the Future here
          // permanently wedged the OS-link queue. Dispatch ownership ends as
          // soon as navigation starts; the destination owns its own lifetime.
          unawaited(_dispatchUrl(c, url).catchError((_) {}));
        }
      } catch (_) {
        // Best-effort: a bad/unresolvable link must never block the app.
      } finally {
        _draining = false;
        if (mounted) _drain();
      }
    });
  }

  Future<void> _dispatchUrl(BuildContext context, String url) {
    final normalized = url.toLowerCase();
    if (normalized.startsWith('navo://passport')) {
      return _openCommunityPassport(context, url);
    }
    if (OsDeepLinkController._isOpenLink(url)) {
      return _openResourceEntry(context, url);
    }
    return openLink(context, url, origin: TelegramLinkOrigin.externalOs);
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
      final target = 'https://navo.social/$path';
      if (TelegramLinkParser.isTelegramLink(target) && context.mounted) {
        await openLink(context, target, origin: TelegramLinkOrigin.externalOs);
      }
      return;
    }
    final slug = params?['entry']?.trim() ?? '';
    if (slug.isEmpty) return;
    // Resolve only the requested entry, without loading the plaza catalog.
    await ResourceController.shared.ensureIdentityLoaded();
    if (!context.mounted) return;
    final entry = await ResourceController.shared.resolveEntryBySlug(slug);
    if (!context.mounted) return;
    if (entry != null) {
      final username = entry.username.trim();
      if (username.isNotEmpty && !username.startsWith('entry-')) {
        await openLink(context, entry.tmeLink);
        return;
      }
      final chatId = entry.chatId;
      if (chatId != null && chatId > 0) {
        NavoRouter.openChatGlobally(
          NavoChatTarget(chatId: chatId, title: entry.title),
        );
        return;
      }
      final invite = entry.inviteLink?.trim() ?? '';
      if (invite.isNotEmpty) {
        await openLink(context, invite);
        return;
      }
    }
    // Fallback: the slug itself looks like a public username.
    if (!slug.startsWith('entry-') && !RegExp(r'^\d+$').hasMatch(slug)) {
      await openLink(context, 'https://navo.social/$slug');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
