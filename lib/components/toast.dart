//
//  toast.dart
//
//  messenger-style transient toast — a dark rounded pill near the bottom that
//  fades in, holds, fades out, and removes itself. Replaces Material SnackBars
//  app-wide (no Material chrome). Capture the overlay synchronously so it still
//  works when called after an `await` (the originating widget may have unmounted).
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import 'package:navo/theme/glass_surface_style.dart';

void showToast(
  BuildContext context,
  String message, {
  Duration visibleFor = const Duration(milliseconds: 1400),
}) => showToastOverlay(
  // OS links can originate at the root Navigator, above its own overlay.
  Overlay.maybeOf(context) ?? Navigator.of(context).overlay!,
  message.l10n(context),
  visibleFor: visibleFor,
);

void showToastOverlay(
  OverlayState overlay,
  String message, {
  Duration visibleFor = const Duration(milliseconds: 1400),
}) {
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Toast(
      message: message,
      visibleFor: visibleFor,
      onClose: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({
    required this.message,
    required this.visibleFor,
    required this.onClose,
  });
  final String message;
  final Duration visibleFor;
  final VoidCallback onClose;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  Timer? _hold;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.duration = MotionLevel.of(context).time(90, 170, 220);
    if (!_started) {
      _started = true;
      _run();
    }
  }

  Future<void> _run() async {
    try {
      await _c.forward().orCancel;
      if (!mounted) return;
      _hold = Timer(widget.visibleFor, () async {
        try {
          await _c.reverse().orCancel;
          if (mounted) widget.onClose();
        } on TickerCanceled {
          /* Disposed during exit. */
        }
      });
    } on TickerCanceled {
      /* Disposed during entrance. */
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final horizontalInset = media.size.width < 104 ? 8.0 : 40.0;
    final bottomGap = (media.size.height * 0.18).clamp(8.0, 96.0);
    return Positioned(
      left: media.padding.left + horizontalInset,
      right: media.padding.right + horizontalInset,
      bottom:
          math.max(media.padding.bottom, media.viewInsets.bottom) + bottomGap,
      // Slide instead of Fade — FadeTransition applies inherited opacity to
      // BackdropFilter inside FrostedSurface, which Impeller rejects on Android.
      child: IgnorePointer(
        child: SlideTransition(
          position: Tween<Offset>(
            begin: Offset(0, MotionLevel.of(context).spatial ? .25 : .08),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic)),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              child: glassSurface(
                semantic: GlassSemantic.control,
                blur: GlassBlur.thick,
                showShadow: true,
                borderRadius: BorderRadius.circular(AppRadius.pill),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 11,
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    widget.message,
                    textAlign: TextAlign.center,
                    style: AppTextStyle.callout(
                      context.colors.textPrimary,
                      weight: AppTextWeight.medium,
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
