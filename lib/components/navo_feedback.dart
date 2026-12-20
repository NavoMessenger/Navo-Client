import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';

/// Keep the editor and its IME connection in place while the outline changes.
/// The wrapper never requests focus or inserts a new tab stop.
class NavoFieldOutline extends StatelessWidget {
  const NavoFieldOutline({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    child: Builder(
      builder: (context) {
        final focused = Focus.of(context).hasFocus;
        final c = context.colors;
        final contrast = MediaQuery.highContrastOf(context);
        return AnimatedContainer(
          duration: AppMotion.duration(context, AppDuration.instant),
          curve: AppMotion.enter,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.control),
            border: Border.all(
              color: focused
                  ? c.linkBlue
                  : contrast
                  ? c.textSecondary
                  : c.divider,
              width: focused
                  ? 2
                  : contrast
                  ? 1
                  : .7,
            ),
          ),
          child: child,
        );
      },
    ),
  );
}

/// One local entrance for an identity or a completed action. No animation
/// controller is kept running for a static page or a reduced-motion user.
class NavoReveal extends StatelessWidget {
  const NavoReveal({super.key, required this.child, this.celebrate = false});
  final Widget child;
  final bool celebrate;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return child;
    if (celebrate)
      return MotionCue(initial: true, kind: MotionKind.celebrate, child: child);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: MotionLevel.of(context).time(95, 175, 225),
      curve: AppMotion.enter,
      child: child,
      builder: (context, progress, child) => Transform.translate(
        offset: Offset(0, (1 - progress) * 8),
        child: Transform.scale(scale: 1 - (1 - progress) * .055, child: child),
      ),
    );
  }
}

/// Static, high-contrast glyph instead of perpetual motion when requested.
/// Loading does not describe a percentage unless the backend provides one.
class NavoBusyIndicator extends StatelessWidget {
  const NavoBusyIndicator({super.key, this.size = 24, this.foreground});
  final double size;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final color = foreground ?? context.colors.linkBlue;
    return SizedBox.square(
      dimension: size,
      child: AppMotion.reduced(context)
          ? Icon(Icons.hourglass_top_rounded, size: size, color: color)
          : CircularProgressIndicator(
              color: color,
              backgroundColor: color.withValues(alpha: .16),
              strokeCap: StrokeCap.round,
              strokeWidth: size > 24 ? 2.8 : 2,
            ),
    );
  }
}
