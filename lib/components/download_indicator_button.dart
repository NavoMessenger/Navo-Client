//
//  download_indicator_button.dart
//
//  Chat-list header affordance for managed downloads: brand ring progress,
//  pause glyph when all paused, check when only recent completed remain,
//  tap opens the search downloads tab.
//

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../settings/download_manager_controller.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import 'app_icons.dart';
import 'desktop.dart';

enum DownloadIndicatorMode { active, paused, recent }

@visibleForTesting
({DownloadIndicatorMode mode, int badgeCount, double? progress})
resolveDownloadIndicatorState({
  required int activeCount,
  required int pausedCount,
  required int recentCount,
  required double? overallFraction,
}) {
  if (activeCount > 0) {
    return (
      mode: DownloadIndicatorMode.active,
      badgeCount: activeCount + pausedCount,
      progress: overallFraction,
    );
  }
  if (pausedCount > 0) {
    return (
      mode: DownloadIndicatorMode.paused,
      badgeCount: pausedCount,
      progress: overallFraction ?? 0,
    );
  }
  return (
    mode: DownloadIndicatorMode.recent,
    badgeCount: recentCount,
    progress: 1,
  );
}

@visibleForTesting
double downloadIndicatorHitExtent({required bool compact}) => compact ? 40 : 44;

class DownloadIndicatorButton extends StatefulWidget {
  const DownloadIndicatorButton({
    super.key,
    required this.onTap,
    this.compact = false,
  });

  final VoidCallback onTap;
  final bool compact;

  @override
  State<DownloadIndicatorButton> createState() =>
      _DownloadIndicatorButtonState();
}

class _DownloadIndicatorButtonState extends State<DownloadIndicatorButton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool _motionAllowed = false;
  bool _foreground = true;
  late final AnimationController _pulse;
  final _controller = DownloadManagerController.shared;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _controller.addListener(_syncPulse);
    _syncPulse();
  }

  @override
  void dispose() {
    _controller.removeListener(_syncPulse);
    _pulse.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionAllowed = MotionLevel.of(context) == MotionLevel.rich;
    _syncPulse();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncPulse();
  }

  void _syncPulse() {
    final active = _foreground && _motionAllowed && _controller.activeCount > 0;
    if (active) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else if (_pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 1;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_controller.hasManagedWork) return const SizedBox.shrink();

    final c = context.colors;
    final activeCount = _controller.activeCount;
    final pausedCount = _controller.pausedCount;
    final recentCount = math.max(
      _controller.completedCount,
      _controller.recentDownloads.length,
    );
    final state = resolveDownloadIndicatorState(
      activeCount: activeCount,
      pausedCount: pausedCount,
      recentCount: recentCount,
      overallFraction: _controller.overallFraction,
    );
    final hasActive = state.mode == DownloadIndicatorMode.active;
    final allPaused = state.mode == DownloadIndicatorMode.paused;
    final onlyRecent = state.mode == DownloadIndicatorMode.recent;
    final tooltip = switch (state.mode) {
      DownloadIndicatorMode.active => AppStrings.t(
        AppStringKeys.downloadManagerActive,
      ),
      DownloadIndicatorMode.paused => AppStrings.t(
        AppStringKeys.downloadManagerPaused,
      ),
      DownloadIndicatorMode.recent => AppStrings.t(
        AppStringKeys.downloadManagerRecent,
      ),
    };
    final icon = switch (state.mode) {
      DownloadIndicatorMode.active => HeroAppIcons.download,
      DownloadIndicatorMode.paused => HeroAppIcons.pause,
      DownloadIndicatorMode.recent => HeroAppIcons.circleCheck,
    };
    final iconColor = onlyRecent || hasActive
        ? context.colors.action
        : c.textSecondary;
    final ringColor = onlyRecent || hasActive
        ? context.colors.action
        : c.textTertiary;

    final hitExtent = downloadIndicatorHitExtent(compact: widget.compact);
    return DesktopClickable(
      onTap: widget.onTap,
      tooltip: tooltip,
      borderRadius: BorderRadius.circular(hitExtent / 2),
      child: SizedBox(
        width: hitExtent,
        height: hitExtent,
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) {
            final glow = hasActive ? (0.08 + 0.10 * _pulse.value) : 0.0;
            return Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.colors.action.withValues(
                      alpha: onlyRecent ? 0.12 : (0.10 + glow * 0.35),
                    ),
                    boxShadow: hasActive
                        ? [
                            BoxShadow(
                              color: context.colors.action.withValues(
                                alpha: glow,
                              ),
                              blurRadius: 8,
                              spreadRadius: 0.5,
                            ),
                          ]
                        : null,
                  ),
                ),
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CustomPaint(
                    painter: _DownloadRingPainter(
                      progress: state.progress,
                      indeterminate: hasActive && state.progress == null,
                      trackColor: context.colors.action.withValues(alpha: 0.22),
                      progressColor: ringColor,
                      sweep: hasActive ? _pulse.value * math.pi * 0.35 : 0,
                    ),
                  ),
                ),
                MotionCue(
                  event: (onlyRecent, allPaused, hasActive),
                  child: AppIcon(
                    icon,
                    size: onlyRecent || allPaused ? 13 : 14,
                    color: iconColor,
                  ),
                ),
                if (state.badgeCount > 1)
                  Positioned(
                    right: 1,
                    top: 1,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 15,
                        minHeight: 15,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 3.5),
                      decoration: BoxDecoration(
                        color: context.colors.action,
                        borderRadius: BorderRadius.circular(AppRadius.small),
                        border: Border.all(color: c.background, width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 2,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        state.badgeCount > 99 ? '99+' : '${state.badgeCount}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: context.colors.onAction,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DownloadRingPainter extends CustomPainter {
  _DownloadRingPainter({
    required this.progress,
    required this.indeterminate,
    required this.trackColor,
    required this.progressColor,
    required this.sweep,
  });

  final double? progress;
  final bool indeterminate;
  final Color trackColor;
  final Color progressColor;
  final double sweep;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 1.2;
    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    final rect = Rect.fromCircle(center: center, radius: radius);
    if (indeterminate) {
      canvas.drawArc(rect, -math.pi / 2 + sweep, math.pi * 0.55, false, arc);
      return;
    }
    final value = (progress ?? 0).clamp(0.0, 1.0);
    if (value <= 0) return;
    canvas.drawArc(rect, -math.pi / 2, value * math.pi * 2, false, arc);
  }

  @override
  bool shouldRepaint(covariant _DownloadRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.indeterminate != indeterminate ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.sweep != sweep;
  }
}
