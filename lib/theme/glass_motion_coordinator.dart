import 'package:flutter/material.dart';
import 'glass_profile.dart';
import 'glass_visual_policy.dart';

enum GlassFlowRole { navigation, control, indicator }

/// One arbiter per Flutter engine/window. Leases are released in the route's
/// finally block, including barrier dismissals and interrupted transitions.
class GlassLightArbiter extends ValueNotifier<Object?> {
  GlassLightArbiter() : super(null);
  static final shared = GlassLightArbiter();
  final List<Object> _overlays = [];
  final List<Object> _navigation = [];
  Object acquireNavigation() {
    final token = Object();
    _navigation.add(token);
    if (value == null) value = token;
    return token;
  }

  void focus(Object token) {
    if (_navigation.remove(token)) _navigation.add(token);
    if (_overlays.isEmpty && _navigation.contains(token)) value = token;
  }

  Object acquireOverlay() {
    final token = Object();
    _overlays.add(token);
    value = token;
    return token;
  }

  void release(Object token) {
    _overlays.remove(token);
    _navigation.remove(token);
    value = _overlays.lastOrNull ?? _navigation.lastOrNull;
  }

  bool owns(Object? token) => identical(value, token);
}

/// Compatibility shell. Material widgets own finite press/hover feedback.
/// It adds no edge painter, ambient clock, masking stroke, or idle animation.
class GlassMotionFocus extends StatelessWidget {
  const GlassMotionFocus({
    super.key,
    required this.enabled,
    required this.child,
    this.overlayLease,
    this.preset = GlassPreset.standard,
    this.borderRadius = const BorderRadius.all(Radius.circular(28)),
    this.insets = EdgeInsets.zero,
    this.showShadow = false,
    this.flowRole = GlassFlowRole.navigation,
  });
  final bool enabled;
  final Widget child;
  final Object? overlayLease;
  final GlassPreset preset;
  final BorderRadius borderRadius;
  final EdgeInsets insets;
  final bool showShadow;
  final GlassFlowRole flowRole;
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: showShadow
        ? DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              boxShadow: GlassVisualPolicy.shadows(
                preset,
                Theme.of(context).brightness,
              ),
            ),
            child: child,
          )
        : child,
  );
}
