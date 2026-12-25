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

import '../chat/link_handler.dart';
import '../theme/theme_pack.dart';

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

  /// Subscribe alongside OsDeepLinkController before launch URIs are replayed.
  void start() {
    if (_started) return;
    _started = true;
    _sub = _appLinks.uriLinkStream.listen(handleUri, onError: (_) {});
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

  Future<void> presentPending(BuildContext context) async {
    if (_presenting || !context.mounted) return;
    final pack = consumePending();
    if (pack == null) return;
    _presenting = true;
    try {
      await applyThemePackFromLink(context, pack);
    } finally {
      _presenting = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }
}
