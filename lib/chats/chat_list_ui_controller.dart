import 'package:flutter/foundation.dart';

/// UI-only state for [ChatListView]. Chat data stays in [ChatListViewModel];
/// this controller owns chrome that used to call [State.setState] on the whole
/// list (proxy badge, plus menu, swipe-open row).
class ChatListUiController extends ChangeNotifier {
  bool _proxyEnabled = false;
  bool _showPlusMenu = false;
  int? _openSwipeChat;

  bool get proxyEnabled => _proxyEnabled;
  bool get showPlusMenu => _showPlusMenu;
  int? get openSwipeChat => _openSwipeChat;

  void setProxyEnabled(bool value) {
    if (_proxyEnabled == value) return;
    _proxyEnabled = value;
    notifyListeners();
  }

  void setShowPlusMenu(bool value) {
    if (_showPlusMenu == value) return;
    _showPlusMenu = value;
    notifyListeners();
  }

  void setOpenSwipeChat(int? chatId) {
    if (_openSwipeChat == chatId) return;
    _openSwipeChat = chatId;
    notifyListeners();
  }
}
