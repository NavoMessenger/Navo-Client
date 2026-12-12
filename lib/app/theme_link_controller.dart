//
//  theme_link_controller.dart
//
//  Receives navo://theme?d=... (and https://navo.im/theme#...) from the OS via
//  app_links, queues a ThemePack until AuthReady + unlocked, then presents the
//  existing preview sheet.
//

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../auth/auth_manager.dart';
import '../chat/link_handler.dart';
import '../settings/app_lock_controller.dart';
import '../theme/theme_pack.dart';
import 'app_navigator.dart';

class ThemeLinkController extends ChangeNotifier {
  ThemeLinkController._();

  static final ThemeLinkController shared = ThemeLinkController._();

  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _sub;
  ThemePack? _pending;
  var _presenting = false;
  var _started = false;

  ThemePack? get pending => _pending;
  bool get isPresenting => _presenting;

  /// Begin listening for cold-start and warm-start URIs.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      final initial = await _appLinks.getInitialLink();
      if (initial != null) handleUri(initial);
    } catch (_) {
      // Plugin unavailable on unsupported platforms — ignore.
    }
    _sub = _appLinks.uriLinkStream.listen(
      handleUri,
      onError: (_) {},
    );
  }

  void handleUri(Uri uri) {
    final pack = ThemePack.tryParseLink(uri.toString());
    if (pack == null) return;
    _pending = pack;
    notifyListeners();
  }

  /// Also accept a raw URL string (tests / manual injection).
  void handleUrl(String url) {
    final pack = ThemePack.tryParseLink(url);
    if (pack == null) return;
    _pending = pack;
    notifyListeners();
  }

  ThemePack? consumePending() {
    final pack = _pending;
    _pending = null;
    return pack;
  }

  /// Re-queue a pack that could not be presented yet (e.g. still locked).
  void restorePending(ThemePack pack) {
    _pending = pack;
    notifyListeners();
  }

  void beginPresenting() => _presenting = true;

  void endPresenting() => _presenting = false;

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }
}

/// Listens for pending theme links and shows the preview when the UI is ready.
class ThemeLinkHost extends StatefulWidget {
  const ThemeLinkHost({super.key, required this.child});

  final Widget child;

  @override
  State<ThemeLinkHost> createState() => _ThemeLinkHostState();
}

class _ThemeLinkHostState extends State<ThemeLinkHost> {
  ThemeLinkController? _links;
  AuthManager? _auth;
  AppLockController? _lock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final links = context.read<ThemeLinkController>();
    final auth = context.read<AuthManager>();
    final lock = context.read<AppLockController>();
    if (!identical(_links, links)) {
      _links?.removeListener(_tryPresent);
      _links = links..addListener(_tryPresent);
    }
    if (!identical(_auth, auth)) {
      _auth?.removeListener(_tryPresent);
      _auth = auth..addListener(_tryPresent);
    }
    if (!identical(_lock, lock)) {
      _lock?.removeListener(_tryPresent);
      _lock = lock..addListener(_tryPresent);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryPresent());
  }

  @override
  void dispose() {
    _links?.removeListener(_tryPresent);
    _auth?.removeListener(_tryPresent);
    _lock?.removeListener(_tryPresent);
    super.dispose();
  }

  void _tryPresent() {
    if (!mounted) return;
    final links = _links;
    if (links == null || links.isPresenting) return;
    if (links.pending == null) return;
    if (_auth?.step is! AuthReady) return;
    final lock = _lock;
    if (lock != null && lock.enabled && lock.locked) return;

    final pack = links.consumePending();
    if (pack == null) return;

    links.beginPresenting();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final ctx = appNavigatorKey.currentContext;
        if (ctx == null || !ctx.mounted) {
          links.restorePending(pack);
          return;
        }
        await applyThemePackFromLink(ctx, pack);
      } finally {
        links.endPresenting();
        // Another link may have arrived while presenting.
        if (mounted) _tryPresent();
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
