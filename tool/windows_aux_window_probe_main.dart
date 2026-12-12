// Account-free native regression probe. Build with:
// flutter build windows --release -t tool/windows_aux_window_probe_main.dart
// NAVO_AUX_PROBE_REPORT selects the JSONL report; NAVO_AUX_PROBE_VIDEO is optional.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:navo/desktop_aux/desktop_aux_window_bootstrap.dart';
import 'package:navo/desktop_aux/desktop_aux_window_protocol.dart';
import 'package:video_player/video_player.dart';

void report(String stage, [Object? detail]) {
  final line = jsonEncode({'stage': stage, 'detail': detail});
  final path = Platform.environment['NAVO_AUX_PROBE_REPORT'];
  if (path != null)
    File(path).writeAsStringSync('$line\n', mode: FileMode.append);
  debugPrint(line);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (await tryRunDesktopAuxWindow()) return;
  final video = Platform.environment['NAVO_AUX_PROBE_VIDEO'];
  VideoPlayerController? mainPlayer;
  if (video != null) {
    fvp.registerWith(
      options: {
        'platforms': ['windows'],
      },
    );
    mainPlayer = VideoPlayerController.file(File(video));
    await mainPlayer.initialize().timeout(const Duration(seconds: 20));
    await mainPlayer.setLooping(true);
    await mainPlayer.play();
  }
  runApp(
    MaterialApp(
      home: Scaffold(
        body: mainPlayer == null
            ? const Text('Native window probe')
            : VideoPlayer(mainPlayer),
      ),
    ),
  );
  try {
    await probe();
    if (mainPlayer != null) {
      if (!mainPlayer.value.isPlaying || mainPlayer.value.hasError) {
        throw StateError('Main-engine player was disrupted');
      }
      await mainPlayer.dispose();
      await fvp.shutdownAndDrain(terminateWorker: true);
    }
    report('passed');
    exit(0);
  } catch (error, stack) {
    report('failed', '$error\n$stack');
    exit(1);
  }
}

Future<void> probe() async {
  final directory = await Directory.systemTemp.createTemp('navo-aux-probe-');
  final image = File('${directory.path}/image.png');
  final data = await rootBundle.load('assets/app_icon.png');
  await image.writeAsBytes(data.buffer.asUint8List());
  Completer<void>? ready;
  Completer<void>? content;
  const host = WindowMethodChannel(
    kDesktopAuxHostChannel,
    mode: ChannelMode.unidirectional,
  );
  await host.setMethodCallHandler((call) async {
    if (call.method == 'ready') {
      if (!ready!.isCompleted) ready.complete();
      return true;
    }
    if (call.method == 'contentReady' && !content!.isCompleted)
      content.complete();
    return true;
  });
  final cycles =
      int.tryParse(Platform.environment['NAVO_AUX_PROBE_CYCLES'] ?? '') ?? 5;
  for (var cycle = 0; cycle < cycles; cycle++) {
    ready = Completer<void>();
    content = Completer<void>();
    report('creating', cycle);
    final window = await WindowController.create(
      WindowConfiguration(
        hiddenAtLaunch: true,
        arguments: DesktopAuxWindowArgs(
          kind: DesktopAuxWindowKind.media,
          accountSlot: 0,
          clientId: 0,
          generation: cycle,
          localeTag: 'zh-Hans',
          themeMode: 'system',
        ).encode(),
      ),
    );
    final peer = WindowMethodChannel(desktopAuxPeerChannel(window.windowId));
    await peer.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'callAudioOccupied':
          return false;
        case 'resolveFile':
          final args = call.arguments as Map;
          return args['fileId'] == 3
              ? Platform.environment['NAVO_AUX_PROBE_VIDEO']
              : image.path;
        case 'loadMediaResume':
          return 0;
        default:
          return true;
      }
    });
    await ready.future.timeout(const Duration(seconds: 20));
    report('ready', cycle);
    final video = Platform.environment['NAVO_AUX_PROBE_VIDEO'];
    await peer.invokeMethod<void>('replaceMedia', {
      'generation': cycle,
      'title': '图片组 / 视频 🪟 $cycle',
      'startIndex': 0,
      'items': [
        for (var id = 1; id <= 2; id++)
          {'fileId': id, 'kind': 'image', 'width': 512, 'height': 512},
        if (video != null)
          {'fileId': 3, 'kind': 'video', 'width': 320, 'height': 240},
      ],
    });
    await window.show();
    await content.future.timeout(const Duration(seconds: 20));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (video != null) {
      await peer.invokeMethod<void>('replaceMedia', {
        'generation': cycle + 1000,
        'title': '视频播放',
        'startIndex': 0,
        'items': [
          {'fileId': 3, 'kind': 'video', 'width': 320, 'height': 240},
        ],
      });
      await Future<void>.delayed(const Duration(seconds: 2));
      final active = await peer.invokeMethod<Map>('resourceSnapshot');
      report('playing', active);
      if (active?['players'] != 1 || active?['textures'] != 1) {
        throw StateError('Video never acquired a native player and texture');
      }
    }
    final snapshot = await peer.invokeMethod<Object?>('prepareShutdown');
    report('drained', snapshot);
    await window.close();
    await peer.setMethodCallHandler(null);
    for (var wait = 0; wait < 100; wait++) {
      if (!(await WindowController.getAll()).any(
        (w) => w.windowId == window.windowId,
      ))
        break;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    final windows = await WindowController.getAll();
    if (windows.length != 1) throw StateError('Child leaked: $windows');
    report('closed', cycle);
  }
  await host.setMethodCallHandler(null);
  await directory.delete(recursive: true);
}
