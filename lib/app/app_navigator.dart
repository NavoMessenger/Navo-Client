import 'package:flutter/widgets.dart';

GlobalKey<NavigatorState> _appNavigatorKey = GlobalKey<NavigatorState>();
int? _navigatorAccountSlot;

GlobalKey<NavigatorState> get appNavigatorKey => _appNavigatorKey;

/// A new account must not inherit routes pushed above the previous home page.
/// Keep only the active key: returning to an account starts a fresh route stack.
GlobalKey<NavigatorState> appNavigatorKeyForAccount(int slot) {
  if (_navigatorAccountSlot != slot) {
    _navigatorAccountSlot = slot;
    _appNavigatorKey = GlobalKey<NavigatorState>();
  }
  return _appNavigatorKey;
}
