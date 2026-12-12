import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_connection_diagnostics.dart';
import 'package:navo/call/call_manager.dart';
import 'package:navo/call/call_media_engine.dart';
import 'package:navo/call/call_ringtone.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/chat/voice_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/call_media');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    test(
      'rings once per phase and stops on connection on ${platform.name}',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        final methods = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (method) async {
          methods.add(method);
          return null;
        });
        final player = CallRingtonePlayer();

        await player.syncPhase(CallPhase.ringingIncoming);
        await player.syncPhase(CallPhase.ringingIncoming);
        await player.syncPhase(CallPhase.exchangingKeys);
        await player.syncPhase(CallPhase.ringingOutgoing);
        await player.dispose();

        expect(methods.map((call) => call.method), [
          'startRingtone',
          'stopRingtone',
          'startRingtone',
          'stopRingtone',
        ]);
        expect(methods[0].arguments['incoming'], true);
        expect(methods[2].arguments['incoming'], false);
        for (final index in [0, 2]) {
          final bytes = methods[index].arguments['audio'] as Uint8List;
          expect(String.fromCharCodes(bytes.take(4)), 'RIFF');
        }
      },
    );
  }

  test('ending during setup cancels ringtone before native playback', () async {
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (method) async {
      methods.add(method.method);
      return null;
    });
    final player = CallRingtonePlayer();

    final starting = player.syncPhase(CallPhase.ringingIncoming);
    await player.stop();
    await starting;

    expect(methods, isEmpty);
  });

  test('repeated stops wait for one native stop before returning', () async {
    final nativeStop = Completer<void>();
    var stopCalls = 0;
    messenger.setMockMethodCallHandler(channel, (method) async {
      if (method.method == 'stopRingtone') {
        stopCalls++;
        await nativeStop.future;
      }
      return null;
    });
    final player = CallRingtonePlayer();
    await player.syncPhase(CallPhase.ringingIncoming);

    final first = player.stop();
    var stopped = false;
    final second = player.stop().then((_) => stopped = true);
    await Future<void>.delayed(Duration.zero);

    expect(stopCalls, 1);
    expect(stopped, false);
    nativeStop.complete();
    await first;
    await second;
    expect(stopped, true);
  });

  for (final isVideo in [false, true]) {
    test(
      'incoming ${isVideo ? 'video' : 'voice'} call rings during media preparation',
      () async {
        final coordinator = CallSessionCoordinator();
        final media = Completer<void>();
        coordinator.registerInterruption(Object(), () => media.future);
        final manager = CallManager(
          coordinator: coordinator,
          engine: NoopCallMediaEngine(),
          diagnostics: CallConnectionDiagnostics(persist: false),
          query: (_, _) async => {},
        );
        final started = Completer<void>();
        final stopped = Completer<void>();
        messenger.setMockMethodCallHandler(channel, (method) async {
          if (method.method == 'startRingtone') started.complete();
          if (method.method == 'stopRingtone') stopped.complete();
        return null;
        });
        try {
          manager.handleUpdate({
            '@type': 'updateCall',
            'call': {
              'id': 42,
              'user_id': 7,
              'is_outgoing': false,
              'is_video': isVideo,
              'state': {'@type': 'callStatePending'},
            },
          });
          await started.future.timeout(const Duration(seconds: 2));
          manager.end();
          await stopped.future.timeout(const Duration(seconds: 2));
        } finally {
          media.complete();
          manager.dispose();
        }
      },
    );
  }

  test('voice notes request media playback on the loudspeaker route', () {
    final config = voicePlaybackAudioSessionConfiguration(Codec.opusOGG);

    expect(config.avAudioSessionCategory, AVAudioSessionCategory.playback);
    expect(config.avAudioSessionMode, AVAudioSessionMode.spokenAudio);
    expect(
      config.androidAudioAttributes?.contentType,
      AndroidAudioContentType.speech,
    );
    expect(config.androidAudioAttributes?.usage, AndroidAudioUsage.media);
  });
}
