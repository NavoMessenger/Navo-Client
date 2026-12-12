import 'package:flutter/widgets.dart';

import '../tdlib/td_client.dart';
import 'navo_router.dart';
import 'route_work_owner.dart';
import 'transition_coordinator.dart';
import 'transition_idle_work.dart';

/// Stable route-local ownership. It never listens to animation ticks or changes
/// TickerMode: visible glass, wallpaper and media keep their existing behavior.
class RouteWorkScope extends StatefulWidget {
  const RouteWorkScope({super.key, required this.child});
  final Widget child;

  static RouteWorkOwner? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_RouteWorkLease>()?.owner;

  @override
  State<RouteWorkScope> createState() => _RouteWorkScopeState();
}

class _RouteWorkScopeState extends State<RouteWorkScope> {
  ModalRoute<dynamic>? _route;
  late final RouteWorkOwner _owner;

  @override
  void initState() {
    super.initState();
    final session = NavoRouter.activeSession;
    final client = TdClient.shared;
    final slot = client.activeSlot;
    final clientId = client.clientId(slot);
    final recovery = client.recoveryGeneration;
    _owner = RouteWorkOwner(
      currentCheck: () =>
          identical(session, NavoRouter.activeSession) &&
          client.activeSlot == slot &&
          client.clientId(slot) == clientId &&
          client.recoveryGeneration == recovery &&
          (_route?.isActive ?? true),
      runCheck: () => _route?.isCurrent ?? true,
      transitionCheck: () =>
          TransitionCoordinator.shared.profile.isAnimating ||
          (_route?.navigator?.userGestureInProgress ?? false),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    TransitionIdleWork.shared.resume();
  }

  @override
  void dispose() {
    _owner.dispose();
    TransitionIdleWork.shared.cancelOwner(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _RouteWorkLease(owner: _owner, child: widget.child);
}

class _RouteWorkLease extends InheritedWidget {
  const _RouteWorkLease({required this.owner, required super.child});
  final RouteWorkOwner owner;
  @override
  bool updateShouldNotify(_RouteWorkLease oldWidget) =>
      oldWidget.owner != owner;
}

/// Mounts only an offscreen/reconstructible preview after motion. Callers must
/// bypass this for the active page so visible content never waits for a queue.
class AfterRouteTransition extends StatefulWidget {
  const AfterRouteTransition({
    super.key,
    required this.builder,
    required this.placeholder,
  });
  final WidgetBuilder builder;
  final Widget placeholder;
  @override
  State<AfterRouteTransition> createState() => _AfterRouteTransitionState();
}

class _AfterRouteTransitionState extends State<AfterRouteTransition> {
  late final RouteWorkOwner _owner;
  bool _ready = false;
  @override
  void initState() {
    super.initState();
    _owner =
        RouteWorkScope.read(context)?.fork() ??
        RouteWorkOwner(currentCheck: () => mounted);
    _ready = !TransitionCoordinator.shared.profile.isAnimating;
    if (!_ready) {
      TransitionIdleWork.shared.enqueue(
        () {
          if (mounted) setState(() => _ready = true);
        },
        isCurrent: () => mounted,
        owner: _owner,
        taskKey: 'mount-preview',
      );
    }
  }

  @override
  void dispose() {
    _owner.dispose();
    TransitionIdleWork.shared.cancelOwner(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ready ? widget.builder(context) : widget.placeholder;
}
