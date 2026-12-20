import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/display_image.dart';
import '../../l10n/app_localizations.dart';
import '../../components/navo_glass_components.dart';
import 'live_photo_player.dart';
import '../composer_local_media.dart';
import '../local_video_thumbnail.dart';
import '../media_preview_policy.dart';
import 'live_photo_service.dart';

/// System-picker files share the same detection and per-item mode as assets.
class LocalLivePhotoPreview extends StatefulWidget {
  const LocalLivePhotoPreview({
    super.key,
    required this.source,
    required this.session,
    required this.onRemove,
  });
  final LivePhotoSource source;
  final LivePhotoSession session;
  final VoidCallback onRemove;
  @override
  State<LocalLivePhotoPreview> createState() => _LocalLivePhotoPreviewState();
}

class _LocalLivePhotoPreviewState extends State<LocalLivePhotoPreview> {
  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
    unawaited(widget.session.inspect(widget.source));
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isVideo =
        classifyLocalMedia(widget.source.path!) == ComposerLocalMediaKind.video;
    final media = MediaQuery.of(context);
    final image = Center(
      child: Image(
        key: ValueKey(widget.source.path),
        image: DisplayImageProvider(
          FileImage(File(widget.source.path!)),
          width: (media.size.width * media.devicePixelRatio).ceil().clamp(
            1,
            2048,
          ),
          height: mediaPreviewDecodeHeight(
            media.size.height,
            media.devicePixelRatio,
          ),
          fit: BoxFit.contain,
        ),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, error, stack) => const Icon(NavoGlyph.image),
      ),
    );
    final still = isVideo
        ? LocalVideoThumbnail(
            path: widget.source.path!,
            fit: BoxFit.contain,
            fallback: const Center(child: Icon(Icons.play_circle)),
          )
        : image;
    final enabled = widget.session.enabled(widget.source);
    return Scaffold(
      appBar: NavoGlassAppBar(
        title: const SizedBox.shrink(),
        actions: [
          NavoGlassIconButton(
            tooltip: AppStrings.t('galleryRemoveSelection'),
            icon: const Icon(NavoGlyph.circleCheck),
            onPressed: () {
              widget.onRemove();
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: enabled
          ? LivePhotoPlayer(
              load: () => widget.session.video(widget.source),
              placeholder: still,
            )
          : still,
      bottomNavigationBar: widget.session.isLive(widget.source)
          ? SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NavoGlassSwitchTile(
                    title: Text(
                      AppStrings.t(
                        enabled ? 'galleryLiveOn' : 'galleryLiveOff',
                      ),
                    ),
                    subtitle: Text(AppStrings.t('galleryLiveHint')),
                    value: enabled,
                    onChanged: (value) =>
                        widget.session.setEnabled(widget.source, value),
                  ),
                ],
              ),
            )
          : null,
    );
  }
}
