import 'dart:ui';

import 'package:flutter/material.dart';

/// A fullscreen media preview keeps the final image's contain geometry.
/// Unlike ambient call backdrops, paging media must never grow a blurred cover
/// to fill its letterbox margins while waiting for a decoded frame.
class MediaViewerPlaceholder extends StatelessWidget {
  const MediaViewerPlaceholder({
    super.key,
    this.image,
    this.child,
    this.mediaIdentity,
  });

  final ImageProvider? image;
  final Widget? child;
  final Object? mediaIdentity;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (image != null)
          Image(
            key: ValueKey(mediaIdentity),
            image: image!,
            fit: BoxFit.contain,
            gaplessPlayback: mediaIdentity != null,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        if (child != null) child!,
      ],
    ),
  );
}

/// Isolated blur for a media thumbnail used as its own letterbox backdrop.
/// Keeping this here prevents content blur from joining the Liquid Glass
/// capture pipeline while allowing chat and call media to share one policy.
class MediaBackdropBlur extends StatelessWidget {
  const MediaBackdropBlur({super.key, required this.child, this.sigma = 16});

  final Widget child;
  final double sigma;

  @override
  Widget build(BuildContext context) => ImageFiltered(
    imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
    child: child,
  );
}

/// Stable, non-black background for media/call surfaces before their first
/// real frame. The blur is static and isolated so it does not participate in
/// the liquid-glass capture pipeline.
class MediaLoadingBackdrop extends StatelessWidget {
  const MediaLoadingBackdrop({
    super.key,
    this.image,
    this.seed = 0,
    this.child,
    this.scrim = 0.30,
  });

  final ImageProvider? image;
  final int seed;
  final Widget? child;
  final double scrim;

  @override
  Widget build(BuildContext context) {
    final hue = ((seed.abs() * 47) % 360).toDouble();
    final top = HSLColor.fromAHSL(1, hue, 0.34, 0.34).toColor();
    final bottom = HSLColor.fromAHSL(1, (hue + 42) % 360, 0.30, 0.13).toColor();
    final provider = image;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [top, bottom],
              ),
            ),
          ),
          if (provider != null)
            Positioned.fill(
              child: ClipRect(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Transform.scale(
                    scale: 1.08,
                    child: Image(
                      key: ValueKey(seed),
                      image: provider,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: scrim.clamp(0, 1)),
            ),
          ),
          if (child != null) Positioned.fill(child: child!),
        ],
      ),
    );
  }
}
