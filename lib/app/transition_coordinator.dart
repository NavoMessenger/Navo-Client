import 'thermal_work_metrics.dart';
import 'dart:async';
import 'dart:developer' as developer;

import 'navigation_frame_trace.dart';
import 'transition_frame_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// The kinds of navigation movement coordinated across the app.
enum TransitionKind { page, modal, tab, drawer, splitDetail }

enum MotionPhase { idle, transitioning }

/// Ephemeral navigation state. It deliberately never changes visual settings.
@immutable
class MotionProfile {
  const MotionProfile({required this.phase, required this.activeKinds});

  final MotionPhase phase;
  final Set<TransitionKind> activeKinds;

  bool get isAnimating => activeKinds.isNotEmpty;
}

/// Process-wide coordinator for page/tab/drawer motion. It intentionally does
/// not inspect frame timings, memory pressure, or accessibility preferences.
class TransitionCoordinator extends ChangeNotifier {
  TransitionCoordinator._();

  static final TransitionCoordinator shared = TransitionCoordinator._();

  bool _notificationScheduled = false;

  void _notifySafely() {
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      notifyListeners();
      return;
    }
    if (_notificationScheduled) return;
    _notificationScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notificationScheduled = false;
      notifyListeners();
    });
  }

  final frameWindows = TransitionFrameWindows();
  final navigationTraces = NavigationFrameTrace();
  void Function(Map<String, Object>)? onNavigationReport;
  Timer? _traceDelivery;

  void finishNavigationTrace(Object? token, NavigationOutcome outcome) {
    if (!kProfileMode || token == null) return;
    navigationTraces.end(token, developer.Timeline.now, outcome);
    _scheduleTraceDelivery();
  }

  void _scheduleTraceDelivery() {
    if (_traceDelivery != null) return;
    _traceDelivery = Timer(const Duration(milliseconds: 1120), () {
      _traceDelivery = null;
      // Diagnostics must not contend with a later route's animation either.
      if (profile.isAnimating) {
        _scheduleTraceDelivery();
        return;
      }
      final views = WidgetsBinding.instance.platformDispatcher.views;
      final refreshRate = views.isEmpty
          ? 60.0
          : views.first.display.refreshRate;
      for (final report in navigationTraces.drain(
        now: developer.Timeline.now,
        refreshRate: refreshRate,
      )) {
        onNavigationReport?.call(report);
      }
      if (navigationTraces.hasFinished) _scheduleTraceDelivery();
    });
  }

  final Set<Object> _activeTransitions = <Object>{};

  static const Duration pageForward = Duration(milliseconds: 180);
  static const Duration pageReverse = Duration(milliseconds: 160);
  static const Duration drawerDuration = Duration(milliseconds: 220);
  static const Duration tabIndicatorDuration = Duration(milliseconds: 110);

  MotionProfile get profile => MotionProfile(
    phase: _activeTransitions.isEmpty
        ? MotionPhase.idle
        : MotionPhase.transitioning,
    activeKinds: Set<TransitionKind>.unmodifiable(
      _activeTransitions.whereType<_TransitionToken>().map(
        (token) => token.kind,
      ),
    ),
  );

  Object begin(TransitionKind kind) {
    final token = _TransitionToken(kind);
    _activeTransitions.add(token);
    if (kProfileMode) frameWindows.begin(token, developer.Timeline.now);
    _notifySafely();
    return token;
  }

  void end(Object? token) {
    if (token == null || !_activeTransitions.remove(token)) return;
    if (kProfileMode) frameWindows.end(token, developer.Timeline.now);
    _notifySafely();
  }
}

class _TransitionToken {
  const _TransitionToken(this.kind);
  final TransitionKind kind;
}

/// Tracks route animations installed by go_router on every navigator.
class MotionNavigatorObserver extends NavigatorObserver {
  // Non-reactive route inspection for deferred UI. No new subscriptions or
  // page rebuilds are introduced when an overlay is pushed.
  static final _topRoutes = Expando<Route<dynamic>>();
  static Route<dynamic>? topRoute(NavigatorState navigator) =>
      _topRoutes[navigator];

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    final owner = navigator;
    if (owner != null) _topRoutes[owner] = topRoute;
    ThermalWorkMetrics.shared.setPage(
      navigationCategory(topRoute.settings).name,
    );
  }

  final Map<Route<dynamic>, _ObservedRoute> _observed = {};

  void _watch(Route<dynamic> route) {
    if (route is! TransitionRoute || _observed.containsKey(route)) return;
    final observed = _ObservedRoute(route, () => _unwatch(route));
    _observed[route] = observed;
    route.completed.then((_) => _unwatch(route));
    route.animation?.addStatusListener(observed.onStatus);
    final status = route.animation?.status;
    if (status != null) observed.onStatus(status);
  }

  void _unwatch(Route<dynamic> route) {
    final observed = _observed.remove(route);
    if (observed == null) return;
    if (identical(_gestureRoute, observed)) _gestureRoute = null;
    observed.gestureActive = false;
    observed.route.animation?.removeStatusListener(observed.onStatus);
    TransitionCoordinator.shared.end(observed.token);
    TransitionCoordinator.shared.finishNavigationTrace(
      observed.traceToken,
      NavigationOutcome.removed,
    );
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _watch(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _unwatch(oldRoute);
    if (newRoute != null) _watch(newRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final observed = _observed[route];
    if (observed == null) return;
    observed.popped = true;
    final status = observed.route.animation?.status;
    if (status == AnimationStatus.dismissed || status == null) {
      _unwatch(route);
    } else {
      // Navigator has popped logically, but the outgoing surface still moves.
      observed.onStatus(status);
    }
  }

  _ObservedRoute? _gestureRoute;

  @override
  void didStartUserGesture(
    Route<dynamic> route,
    Route<dynamic>? previousRoute,
  ) {
    _watch(route);
    final observed = _observed[route];
    _gestureRoute = observed;
    observed?.startGesture();
  }

  @override
  void didStopUserGesture() {
    final observed = _gestureRoute;
    _gestureRoute = null;
    if (observed == null) return;
    observed.gestureActive = false;
    final status = observed.route.animation?.status;
    if (status != null) observed.onStatus(status);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _unwatch(route);
}

NavigationPageCategory navigationCategory(RouteSettings settings) {
  final arguments = settings.arguments;
  final category = arguments is Map
      ? arguments['navo.navigation.category']
      : null;
  for (final value in NavigationPageCategory.values) {
    if (category == value.name) return value;
  }
  final segments =
      Uri.tryParse(settings.name ?? '')?.pathSegments ?? const <String>[];
  if (segments.contains('profile') ||
      segments.contains('info') ||
      segments.contains('user')) {
    return NavigationPageCategory.profile;
  }
  if (segments.contains('media')) return NavigationPageCategory.media;
  if (segments.contains('settings')) return NavigationPageCategory.settings;
  if (segments.contains('chat')) return NavigationPageCategory.chat;
  return NavigationPageCategory.other;
}

class _ObservedRoute {
  _ObservedRoute(this.route, this.onDismissed);
  final TransitionRoute<dynamic> route;
  final VoidCallback onDismissed;
  bool popped = false;
  bool gestureActive = false;
  Object? token, traceToken;
  NavigationMotion? traceMotion;

  void _begin(NavigationMotion motion) {
    final coordinator = TransitionCoordinator.shared;
    token ??= coordinator.begin(
      route is PageRoute ? TransitionKind.page : TransitionKind.modal,
    );
    if (kProfileMode && traceToken == null) {
      traceMotion = motion;
      traceToken = coordinator.navigationTraces.begin(
        navigationCategory(route.settings),
        motion,
        developer.Timeline.now,
      );
    }
  }

  void startGesture() {
    gestureActive = true;
    _begin(NavigationMotion.gesture);
  }

  void onStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.reverse) {
      if (kProfileMode &&
          status == AnimationStatus.reverse &&
          traceMotion == NavigationMotion.enter) {
        TransitionCoordinator.shared.finishNavigationTrace(
          traceToken,
          NavigationOutcome.cancelled,
        );
        traceToken = null;
        traceMotion = null;
      }
      _begin(
        status == AnimationStatus.reverse
            ? NavigationMotion.back
            : NavigationMotion.enter,
      );
    } else if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      // Interactive back can remain at an endpoint while the finger is down.
      if (gestureActive) return;
      final coordinator = TransitionCoordinator.shared;
      coordinator.end(token);
      token = null;
      coordinator.finishNavigationTrace(
        traceToken,
        traceMotion == NavigationMotion.gesture &&
                status == AnimationStatus.completed
            ? NavigationOutcome.cancelled
            : NavigationOutcome.completed,
      );
      traceToken = null;
      traceMotion = null;
      if (popped && status == AnimationStatus.dismissed) onDismissed();
    }
  }
}
