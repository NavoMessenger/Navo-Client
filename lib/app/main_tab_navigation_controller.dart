import 'package:flutter/widgets.dart';

/// Owns presentation-only state for [MainTabView]. Page stacks and selected
/// destinations belong exclusively to go_router.
class MainTabNavigationController extends ChangeNotifier {
  double? _sidebarWidth;
  double _videoSplitFraction = 0.42;

  double? get sidebarWidth => _sidebarWidth;
  double get videoSplitFraction => _videoSplitFraction;

  void setSidebarWidth(double? width) {
    if (_sidebarWidth == width) return;
    _sidebarWidth = width;
    notifyListeners();
  }

  void setVideoSplitFraction(double fraction) {
    final next = fraction.clamp(0.25, 0.72).toDouble();
    if (_videoSplitFraction == next) return;
    _videoSplitFraction = next;
    notifyListeners();
  }
}
