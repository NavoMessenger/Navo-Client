//
//  drawer_controller.dart
//
//  Drives the adaptive account panel, shared across tabs so any tab header's
//  avatar can open it. The presentation is chosen by MainTabView.
//

import 'dart:async';

import 'package:flutter/scheduler.dart';

import '../app/transition_coordinator.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';

class DrawerController extends ChangeNotifier {
  bool _isOpen = false;
  bool _isAnimating = false;
  Timer? _settleTimer;
  Object? _motionToken;

  bool get isOpen => _isOpen;

  /// True while the account panel is sliding open/closed. Callers should
  /// disable [BackdropFilter] blur during this window — live blur trailing a
  /// moving frosted surface leaves ghost frames on Impeller (esp. Android).
  bool get isAnimating => _isAnimating;

  void open() {
    if (_isOpen) return;
    _isOpen = true;
    _markAnimating();
    notifyListeners();
  }

  void close() {
    if (!_isOpen) return;
    _isOpen = false;
    _markAnimating();
    notifyListeners();
  }

  void toggle() => _isOpen ? close() : open();

  void _markAnimating() {
    _settleTimer?.cancel();
    _isAnimating = true;
    _motionToken ??= TransitionCoordinator.shared.begin(TransitionKind.drawer);
    _settleTimer = Timer(AppDuration.drawer, () {
      if (!_isAnimating) return;
      _isAnimating = false;
      TransitionCoordinator.shared.end(_motionToken);
      _motionToken = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    TransitionCoordinator.shared.end(_motionToken);
    super.dispose();
  }
}

/// Tracks explicit full-screen content that affects chrome outside the router
/// tree (currently the floating music player). Page-stack visibility is owned
/// by go_router and must not be mirrored here.
class TabBarVisibility extends ChangeNotifier {
  /// Active instance for overlays outside the [Provider] tree (e.g. music player).
  static TabBarVisibility? instance;

  TabBarVisibility() {
    instance = this;
  }

  int _chatSuppressions = 0;
  bool _notifyScheduled = false;

  bool get isChatSuppressed => _chatSuppressions > 0;

  void retainChatSuppression() {
    _chatSuppressions++;
    _notifyListenersSafely();
  }

  void releaseChatSuppression() {
    if (_chatSuppressions == 0) return;
    _chatSuppressions--;
    _notifyListenersSafely();
  }

  void _notifyListenersSafely() {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      notifyListeners();
      return;
    }
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      notifyListeners();
    });
  }
}
