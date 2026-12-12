// Isolated native playback probe: no accounts or TDLib are started.
// NAVO_ALLOW_DUPLICATE_INSTANCE=1 is required beside a running desktop client.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';
import 'package:navo/chat/shared_tgs_repository.dart';
import 'package:navo/chat/demand_animation_frame_clock.dart';
import 'package:window_manager/window_manager.dart';
import 'package:navo/components/navo_glass_components.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  fvp.registerWith();
  if (Platform.environment['NAVO_PROBE_TGS'] != '1') {
    final metadata = await fvp.probeMediaMetadata(
      Platform.environment['NAVO_PROBE_PATH']!,
    );
    debugPrint('ANIMATION_PROBE_METADATA $metadata');
  }
  await windowManager.ensureInitialized();
  await windowManager.setSize(const Size(1100, 800));
  final cache = int.tryParse(Platform.environment['NAVO_PROBE_GPU_MIB'] ?? '');
  if (cache != null) {
    await SystemChannels.skia.invokeMethod<void>(
      'Skia.setResourceCacheMaxBytes',
      cache << 20,
    );
  }
  runApp(
    glass.LiquidGlassWidgets.wrap(child: const MaterialApp(home: _Probe())),
  );
}

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  SharedVideoAnimationLease? _lease;
  SharedTgsLease? _tgs;
  VoidCallback? _stopClock;
  String _phase = 'idle';
  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  void _sample(String phase) {
    debugPrint(
      'ANIMATION_MEMORY ${jsonEncode({'phase': phase, 'rss': ProcessInfo.currentRss, 'peakRss': ProcessInfo.maxRss, 'physicalWidth': View.of(context).physicalSize.width, 'physicalHeight': View.of(context).physicalSize.height, for (final entry in SharedTgsRepository.shared.debugSnapshot.entries) 'tgs_${entry.key}': entry.value, ...SharedVideoAnimationRepository.shared.debugSnapshot})}',
    );
  }

  Future<void> _run() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    _sample('idle');
    if (Platform.environment['NAVO_PROBE_TGS'] == '1') {
      _tgs = await SharedTgsRepository.shared.acquire(
        key: const SharedAnimationSourceKey(
          accountSlot: 0,
          fileId: 1,
          format: SharedAnimationFormat.tgs,
          physicalSizeBucket: 720,
          mode: SharedAnimationMode.loop,
        ),
        path: Platform.environment['NAVO_PROBE_PATH']!,
      );
      _stopClock = AnimationFrameClock.shared.subscribe((_) => _changed());
    } else {
      _lease = await SharedVideoAnimationRepository.shared.acquire(
        key: const SharedAnimationSourceKey(
          accountSlot: 0,
          fileId: 1,
          format: SharedAnimationFormat.mpeg4,
          physicalSizeBucket: 720,
          mode: SharedAnimationMode.loop,
        ),
        path: Platform.environment['NAVO_PROBE_PATH']!,
        owner: MediaSessionOwner.decorative,
      );
      _lease
        ?..addListener(_changed)
        ..updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    }
    if (!mounted) {
      _lease?.release();
      _tgs?.release();
      return;
    }
    setState(() => _phase = 'playing');
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(const Duration(seconds: 5));
      _sample('playing-${(i + 1) * 5}s');
    }
    _lease?.removeListener(_changed);
    _lease?.release();
    _tgs?.release();
    _tgs = null;
    _stopClock?.call();
    _lease = null;
    setState(() => _phase = 'released');
    await Future<void>.delayed(const Duration(seconds: 8));
    _sample('released');
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _controls() {
    Widget row = Row(
      children: [
        for (var i = 0; i < 6; i++) ...[
          if (Platform.environment['NAVO_PROBE_NATIVE_ICONS'] == '1')
            NavoGlassIconButton(
              icon: const Icon(Icons.add),
              onPressed: () {},
              size: 56,
            )
          else
            glass.AdaptiveGlass(
              useOwnLayer: true,
              quality: glass.GlassQuality.premium,
              shape: const glass.LiquidRoundedSuperellipse(borderRadius: 24),
              settings: const glass.LiquidGlassSettings(blur: 12),
              child: SizedBox(
                width: 80,
                height: 56,
                child: Center(child: Text('$i')),
              ),
            ),
          const SizedBox(width: 12),
        ],
      ],
    );
    if (Platform.environment['NAVO_PROBE_SHARED_ICONS'] == '1') {
      row = NavoSharedIconGlass(child: row);
    }
    return row;
  }

  @override
  Widget build(BuildContext context) {
    Widget content = Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: _tgs != null
              ? CustomPaint(
                  size: const Size(720, 540),
                  painter: _TgsPainter(_tgs!),
                )
              : _lease?.image == null
              ? Text(_phase)
              : RawImage(image: _lease!.image, width: 720, height: 540),
        ),
        if (Platform.environment['NAVO_PROBE_GLASS'] == '1')
          Positioned(top: 20, left: 20, right: 20, child: _controls()),
      ],
    );
    if (Platform.environment['NAVO_PROBE_GROUP'] == '1') {
      content = glass.GlassBackdropGroup(child: content);
    }
    return Scaffold(body: content);
  }
}

class _TgsPainter extends CustomPainter {
  _TgsPainter(this.lease);
  final SharedTgsLease lease;
  @override
  void paint(Canvas canvas, Size size) =>
      lease.paint(canvas, Offset.zero & size);
  @override
  bool shouldRepaint(_TgsPainter oldDelegate) => true;
}
