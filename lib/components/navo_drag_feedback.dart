import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';

/// Visual feedback only: the existing drop target owns validation and commit.
/// Keep this mounted across enter/exit so a cancelled drag reverses in place.
class NavoDropFeedback extends StatelessWidget {
  const NavoDropFeedback({
    super.key,
    required this.active,
    required this.label,
  });

  final bool active;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return IgnorePointer(
      child: ExcludeSemantics(
        excluding: !active,
        child: AnimatedOpacity(
          opacity: active ? 1 : 0,
          duration: AppMotion.duration(context, AppDuration.fast),
          curve: AppMotion.enter,
          child: Semantics(
            liveRegion: active,
            label: label,
            child: ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: opaqueSurfaceColor(context).withValues(
                    alpha:
                        glassStyleOf(context).isReduced ||
                            MediaQuery.highContrastOf(context)
                        ? 1
                        : .88,
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(color: c.linkBlue, width: 2),
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.file_download_outlined,
                          size: 36,
                          color: c.linkBlue,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          style: AppTextStyle.title(c.textPrimary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared lift preview for every existing reorderable list. The framework
/// continues to own placeholders, autoscroll, cancellation and drop semantics.
Widget navoReorderProxy(Widget child, int index, Animation<double> animation) =>
    Builder(
      builder: (context) {
        final reduced = AppMotion.reduced(context);
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final t = reduced
                ? 0.0
                : Curves.easeOutCubic.transform(animation.value);
            return Transform.scale(
              scale: 1 + .015 * t,
              child: Material(
                color: opaqueSurfaceColor(context, elevated: true),
                elevation: reduced ? 0 : 8 * t,
                shadowColor: Colors.black.withValues(alpha: .24),
                borderRadius: BorderRadius.circular(AppRadius.control),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
            );
          },
        );
      },
    );

/// Snap only near a valid edge; leave deliberate positions in the middle alone.
Offset navoSnapToEdges(Offset offset, Rect bounds, {double distance = 24}) {
  double snap(double value, double low, double high) {
    final clamped = value.clamp(low, high).toDouble();
    final toLow = (clamped - low).abs();
    final toHigh = (high - clamped).abs();
    if (toLow <= distance && toLow <= toHigh) return low;
    if (toHigh <= distance) return high;
    return clamped;
  }

  return Offset(
    snap(offset.dx, bounds.left, bounds.right),
    snap(offset.dy, bounds.top, bounds.bottom),
  );
}
