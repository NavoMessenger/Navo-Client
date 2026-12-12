import 'package:flutter/widgets.dart';

/// Keeps the preview visible until the replacement image has a decoded frame.
/// A local file path alone does not mean the image is ready to paint.
class FirstFrameImage extends StatelessWidget {
  const FirstFrameImage({
    super.key,
    required this.image,
    required this.placeholder,
    this.fit = BoxFit.contain,
    this.mediaIdentity,
    this.onFrame,
    this.filterQuality = FilterQuality.medium,
  });

  final VoidCallback? onFrame;
  final ImageProvider? image;
  final Widget placeholder;
  final BoxFit fit;
  final FilterQuality filterQuality;

  /// Retain an already decoded frame across provider/size upgrades only for
  /// this media identity. Changing identities immediately clears old pixels.
  final Object? mediaIdentity;

  @override
  Widget build(BuildContext context) {
    final provider = image;
    if (provider == null) return placeholder;
    return Image(
      key: ValueKey(mediaIdentity),
      image: provider,
      fit: fit,
      filterQuality: filterQuality,
      gaplessPlayback: mediaIdentity != null,
      // A different media item must never retain the previous item's pixels.
      // While decoding, the caller's preview belongs to the current item.
      frameBuilder: (context, child, frame, synchronous) {
        if ((synchronous || frame != null) && onFrame != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) onFrame?.call();
          });
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            if (frame == null && !synchronous)
              Positioned.fill(child: placeholder),
            Positioned.fill(child: child),
          ],
        );
      },
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}
