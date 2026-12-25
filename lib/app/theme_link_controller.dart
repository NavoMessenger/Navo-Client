//
//  theme_link_controller.dart
//
//  Receives navo://theme?d=... (and https://navo.im/theme#...) from the OS via
//  app_links, queues a ThemePack until AuthReady + unlocked, then presents the
//  existing preview sheet.
//

import 'package:flutter/widgets.dart';

import '../chat/link_handler.dart';
import '../theme/theme_pack.dart';

class ThemeLinkController extends ChangeNotifier {
  ThemeLinkController._();

  static final ThemeLinkController shared = ThemeLinkController._();

  ThemePack? _pending;
  var _presenting = false;

  ThemePack? get pending => _pending;
  bool get isPresenting => _presenting;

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
}
