import 'dart:async';
import 'badge_motion.dart';
import 'badge_motion_player.dart';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:video_player/video_player.dart';

import '../components/viewport_visibility.dart';
import '../media/media_session_coordinator.dart';

/// Published artwork has immutable sibling objects. A private draft always needs
/// its own signed URL, never reuse the cover token or infer a private path.
Uri? badgeMediaUri(String cover, {String? draft}) {
  final u = Uri.tryParse(cover);
  if (u == null || u.scheme != 'https' || u.host.isEmpty) return null;
  if (draft != null) {
    final v = Uri.tryParse(draft);
    if (v == null ||
        v.scheme != 'https' ||
        v.host.isEmpty ||
        v.origin != u.origin ||
        !u.path.endsWith('/emblem.png') ||
        !v.path.startsWith(u.path.substring(0, u.path.lastIndexOf('/') + 1)) ||
        !RegExp(r'/motion\.(mp4|webm|gif|webp|json)$').hasMatch(v.path))
      return null;
    return v;
  }
  if (u.hasQuery ||
      u.hasFragment ||
      !RegExp(
        r'/community-badge-art/[a-f0-9-]{36}/artwork\.(mp4|webm|gif|webp|json)\.png$',
      ).hasMatch(u.path))
    return null;
  return u.replace(path: u.path.substring(0, u.path.length - 4));
}

class BadgeMediaView extends StatelessWidget {
  const BadgeMediaView(
    this.cover, {
    super.key,
    required this.fallback,
    this.draft,
    this.loop = false,
    this.enabled = true,
    this.compact = false,
  });
  final String cover;
  final String? draft;
  final Widget fallback;
  final bool enabled, compact, loop;
  @override
  Widget build(BuildContext context) {
    final fallback = cover.startsWith('data:image/png;fit=2;base64,')
        ? Image(image: badgePreviewProvider(cover), fit: BoxFit.contain)
        : this.fallback;
    final animate =
        enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.of(context);
    if (badgeEffect(cover) != null) {
      return ViewportVisibility(
        useGlobalBounds: true,
        builder: (context, visible) => visible || !enabled
            ? BadgeMotionPlayer(
                cover,
                key: ValueKey(cover),
                fallback: fallback,
                play: visible && animate,
                loop: loop,
                compact: compact,
              )
            : fallback,
      );
    }
    final media = badgeMediaUri(cover, draft: draft);
    if (!enabled || media == null || MediaQuery.disableAnimationsOf(context))
      return fallback;
    final ext = media.path.split('.').last;
    // No hardware video decoders for each row of a scrolling list.
    if (compact && (ext == 'mp4' || ext == 'webm')) return fallback;
    return ViewportVisibility(
      useGlobalBounds: true,
      builder: (context, visible) {
        if (!visible || !TickerMode.of(context)) return fallback;
        return switch (ext) {
          'json' => Lottie.network(
            media.toString(),
            fit: BoxFit.contain,
            repeat: loop,
            frameRate: compact ? const FrameRate(24) : FrameRate.composition,
            errorBuilder: (_, _, _) => fallback,
            frameBuilder: (_, child, composition) =>
                composition == null ? fallback : child,
          ),
          'mp4' ||
          'webm' => _Video(media, fallback, loop, key: ValueKey(media)),
          _ => Image.network(
            media.toString(),
            fit: BoxFit.contain,
            cacheWidth: compact ? 144 : 512,
            frameBuilder: (_, child, frame, sync) =>
                sync || frame != null ? child : fallback,
            errorBuilder: (_, _, _) => fallback,
          ),
        };
      },
    );
  }
}

class _Video extends StatefulWidget {
  const _Video(this.uri, this.cover, this.loop, {super.key});
  final bool loop;
  final Uri uri;
  final Widget cover;
  @override
  State<_Video> createState() => _VideoState();
}

class _VideoState extends State<_Video> {
  VideoPlayerController? controller;
  bool ready = false;
  @override
  void initState() {
    super.initState();
    unawaited(start());
  }

  Future<void> start() async {
    try {
      final c = controller = MediaSessionCoordinator.shared
          .createNetworkController(
            widget.uri,
            textureBudget: const Size.square(640),
          );
      await c.initialize().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      await c.setVolume(0);
      await c.setLooping(widget.loop);
      if (!mounted) return;
      await c.play();
      if (mounted) setState(() => ready = true);
    } catch (_) {
      release();
    }
  }

  void release() {
    final c = controller;
    controller = null;
    if (c != null)
      unawaited(MediaSessionCoordinator.shared.disposeController(c));
  }

  @override
  void dispose() {
    release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (!ready || c == null) return widget.cover;
    return ValueListenableBuilder(
      valueListenable: c,
      builder: (_, v, child) => v.hasError || v.size.isEmpty
          ? widget.cover
          : FittedBox(
              fit: BoxFit.contain,
              clipBehavior: Clip.hardEdge,
              child: SizedBox.fromSize(size: v.size, child: child),
            ),
      child: VideoPlayer(c),
    );
  }
}
