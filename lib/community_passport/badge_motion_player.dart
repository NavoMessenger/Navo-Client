import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lottie/lottie.dart';
import 'badge_motion.dart';

ImageProvider badgePreviewProvider(String url) {
  final raw = badgeCover(url);
  return raw.startsWith('data:image/png;fit=2;base64,')
      ? MemoryImage(base64Decode(raw.split(',').last))
      : NetworkImage(raw);
}

Future<LottieComposition> badgeComposition(
  String cover,
  ui.Image source,
) async {
  final effect = badgeEffect(cover);
  if (effect == null) throw const FormatException('invalid_motion');
  final folder =
      cover.contains('artwork.photo.png') ||
          cover.contains('&fit=2') ||
          cover.startsWith('data:image/png;fit=2;')
      ? 'badge_photo_motion'
      : 'badge_motion';
  final scene = await LottieComposition.fromByteData(
    await rootBundle.load('assets/$folder/$effect.json'),
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const target = Size.square(512);
  final size = Size(source.width.toDouble(), source.height.toDouble());
  final dst = applyBoxFit(BoxFit.contain, size, target).destination;
  canvas.drawImageRect(
    source,
    Offset.zero & size,
    Alignment.center.inscribe(dst, Offset.zero & target),
    Paint()..filterQuality = FilterQuality.high,
  );
  final picture = recorder.endRecording();
  try {
    scene.images['mark']!.loadedImage = await picture.toImage(512, 512);
  } finally {
    picture.dispose();
  }
  return scene;
}

class BadgeMotionPlayer extends StatefulWidget {
  const BadgeMotionPlayer(
    this.url, {
    super.key,
    required this.fallback,
    required this.play,
    required this.loop,
    required this.compact,
  });
  final String url;
  final Widget fallback;
  final bool play, loop, compact;
  @override
  State<BadgeMotionPlayer> createState() => _BadgeMotionPlayerState();
}

class _BadgeMotionPlayerState extends State<BadgeMotionPlayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
    value: 1,
  );
  LottieComposition? scene;
  Timer? delay;
  static final _pending = <_BadgeMotionPlayerState>{};
  static int _running = 0;
  bool _hasSlot = false;
  bool foreground = true;
  void _release() {
    _pending.remove(this);
    if (!_hasSlot) return;
    _hasSlot = false;
    _running--;
    scheduleMicrotask(_pump);
  }

  static void _pump() {
    while (_pending.isNotEmpty && _running < 3) {
      final item = _pending.first;
      _pending.remove(item);
      if (!item.mounted || !item.foreground || !item.widget.play) continue;
      _running++;
      item._hasSlot = true;
      item.controller.forward(from: 0).whenCompleteOrCancel(item._release);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(load());
  }

  Future<void> load() async {
    // The framework's composition cache keys asset files without their image
    // providers. Parse a private composition to avoid borrowing another logo.
    final stream = badgePreviewProvider(
      widget.url,
    ).resolve(ImageConfiguration.empty);
    final loaded = Completer<ImageInfo>();
    final listener = ImageStreamListener(
      (info, sync) {
        if (!loaded.isCompleted) {
          loaded.complete(info);
        } else {
          info.dispose();
        }
      },
      onError: (Object e, StackTrace? st) {
        if (!loaded.isCompleted) loaded.completeError(e);
      },
    );
    stream.addListener(listener);
    try {
      final image = await loaded.future.timeout(const Duration(seconds: 15));
      try {
        if (!mounted) return;
        final next = await badgeComposition(widget.url, image.image);
        if (!mounted) {
          next.images['mark']?.loadedImage?.dispose();
          return;
        }
        setState(() => scene = next);
        sync();
      } finally {
        image.dispose();
      }
    } catch (_) {
      /* Keep the original cover. */
    } finally {
      stream.removeListener(listener);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    sync();
  }

  @override
  void didUpdateWidget(BadgeMotionPlayer old) {
    super.didUpdateWidget(old);
    if (widget.play != old.play || widget.loop != old.loop) sync();
  }

  void sync() {
    delay?.cancel();
    controller.stop();
    _release();
    if (!foreground || !widget.play || scene == null) {
      controller.value = 1;
      return;
    }
    delay = Timer(Duration(milliseconds: widget.compact ? 280 : 0), () {
      if (!mounted) return;
      if (widget.compact && !widget.loop) {
        _pending.add(this);
        _pump();
        return;
      }
      controller.reset();
      if (widget.loop) {
        controller.repeat();
      } else {
        controller.forward();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    delay?.cancel();
    _release();
    controller.dispose();
    scene?.images['mark']?.loadedImage?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (scene == null) return widget.fallback;
    final child = RepaintBoundary(
      child: Lottie(
        composition: scene!,
        controller: controller,
        fit: BoxFit.contain,
        frameRate: widget.compact ? const FrameRate(24) : FrameRate.composition,
      ),
    );
    if (widget.compact || widget.loop || !widget.play) return child;
    return GestureDetector(
      onTap: () => controller.forward(from: 0),
      child: child,
    );
  }
}
