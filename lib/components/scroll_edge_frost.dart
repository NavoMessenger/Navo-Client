import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../theme/adaptive_glass.dart';
import '../theme/glass_performance_controller.dart';
import '../theme/glass_surface_style.dart';
import '../theme/glass_visual_policy.dart';

/// Supplies the split pane's corner geometry to effects painted inside routes.
class ScrollEdgeClipScope extends InheritedWidget {
  const ScrollEdgeClipScope({
    super.key,
    required this.borderRadius,
    required super.child,
  });

  final BorderRadius borderRadius;

  static BorderRadius radiusOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ScrollEdgeClipScope>()
          ?.borderRadius ??
      BorderRadius.zero;

  @override
  bool updateShouldNotify(ScrollEdgeClipScope oldWidget) =>
      oldWidget.borderRadius != borderRadius;
}

/// A tint fade behind scrolling chrome, with optional local backdrop blur.
class ScrollEdgeFrost extends StatefulWidget {
  const ScrollEdgeFrost({
    super.key,
    required this.insets,
    this.blurBackdrop = false,
    this.borderRadius = BorderRadius.zero,
  });

  final EdgeInsets insets;
  final bool blurBackdrop;
  final BorderRadius borderRadius;

  @override
  State<ScrollEdgeFrost> createState() => _ScrollEdgeFrostState();
}

class _ScrollEdgeFrostState extends State<ScrollEdgeFrost> {
  final _backdropKey = BackdropKey();
  bool _overBudget = false;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final style = glassStyleOf(context);
    final alpha = GlassVisualPolicy.scrollEdgeOpacity(
      style,
      brightness,
      blurBackdrop: widget.blurBackdrop,
    );
    final insets = widget.insets;
    if (alpha == 0 || (insets.top <= 0 && insets.bottom <= 0)) {
      return const SizedBox.shrink();
    }
    double sigma = 0;
    if (widget.blurBackdrop) {
      final size = MediaQuery.sizeOf(context);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final budgetMiB = switch (defaultTargetPlatform) {
        TargetPlatform.android || TargetPlatform.iOS => 20,
        _ => 12,
      };
      // The adaptive root checks the whole FlutterView even when a pane
      // overrides MediaQuery. Keep a local guard for stand-alone surfaces.
      final limited =
          GlassPerformanceScope.maybeOf(context)?.avoidBackdrop ?? false;
      _overBudget = GlassPerformanceController.exceedsWindowBudget(
        physicalWidth: size.width * dpr,
        physicalHeight: size.height * dpr,
        wasOverBudget: _overBudget,
        limitMiB: budgetMiB,
      );
      if (!_overBudget && !limited && !size.isEmpty) {
        // The two chat strips have their own readability requirement.
        // A glass-quality downgrade lowers their strength without removing them.
        sigma = switch (style.mode) {
          GlassPerformanceMode.effects => 18,
          GlassPerformanceMode.auto =>
            style.quality == glass.GlassQuality.minimal ? 10 : 14,
          GlassPerformanceMode.powerSave => 9,
        };
      }
    }
    final tint = (brightness == Brightness.dark ? Colors.black : Colors.white)
        .withValues(alpha: alpha);
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Keep the strips disjoint so they can share the backdrop capture.
          final maxHeight =
              constraints.maxHeight * (widget.blurBackdrop ? .34 : .24);
          // Keep chat frost within the measured bars so the first and last
          // readable lines sit outside the tint and backdrop filter.
          final fadeExtension = widget.blurBackdrop ? 0.0 : 16.0;

          Widget strip({required bool top, required double height}) {
            final tintFade = DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                  end: top ? Alignment.bottomCenter : Alignment.topCenter,
                  colors: [
                    tint,
                    tint.withValues(alpha: alpha * .48),
                    tint.withValues(alpha: alpha * .10),
                    tint.withValues(alpha: 0),
                  ],
                  stops: const [0, .4, .72, 1],
                ),
              ),
            );
            return Positioned(
              top: top ? 0 : null,
              bottom: top ? null : 0,
              left: 0,
              right: 0,
              height: height,
              child: sigma == 0
                  ? tintFade
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        glass.ProgressiveBlur(
                          backdropKey: _backdropKey,
                          direction: top
                              ? glass.ProgressiveBlurDirection.topToBottom
                              : glass.ProgressiveBlurDirection.bottomToTop,
                          maxSigma: sigma,
                          falloff: .85,
                        ),
                        tintFade,
                      ],
                    ),
            );
          }

          final strips = Stack(
            children: [
              if (insets.top > 0)
                strip(
                  top: true,
                  height: math.min(insets.top + fadeExtension, maxHeight),
                ),
              if (insets.bottom > 0)
                strip(
                  top: false,
                  height: math.min(
                    insets.bottom + fadeExtension,
                    widget.blurBackdrop ? maxHeight : math.min(116, maxHeight),
                  ),
                ),
            ],
          );
          // The filter's own rectangular clip limits the band height. Keep
          // the pane contour in the same subtree as its filtered output.
          return widget.borderRadius == BorderRadius.zero
              ? strips
              : ClipRRect(borderRadius: widget.borderRadius, child: strips);
        },
      ),
    );
  }
}
