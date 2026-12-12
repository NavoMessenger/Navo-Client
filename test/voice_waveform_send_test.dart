import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/desktop_voice_recorder.dart';
import 'package:navo/chat/pending_voice_preview.dart';
import 'package:navo/chat/voice_waveform.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'five-bit encoding preserves every amplitude across byte boundaries',
    () {
      final samples = List.generate(32, (i) => i);
      expect(decodeVoiceWaveform(encodeVoiceWaveform(samples)), samples);
      expect(encodeVoiceWaveform([0, 31, 31, 31]), '4P8P');
      expect(encodeVoiceWaveform([]), isEmpty);
    },
  );

  test('recorded microphone peaks produce a non-flat 100-sample envelope', () {
    final recording = RecordedVoiceWaveform();
    for (final peak in [0.0, .01, .05, .1, .5, 1.0, .2, 0.0]) {
      recording.addLevel(peak);
    }
    final encoded = recording.encode();
    final samples = decodeVoiceWaveform(encoded);
    expect(base64Decode(encoded).length, 63);
    expect(samples.length, 100);
    expect(samples.toSet().length, greaterThan(3));
    expect(samples.first, 0);
    expect(samples[65], 31);
    expect(samples.last, 0);
  });

  test('empty, silent and invalid readings never invent waveform peaks', () {
    final recording = RecordedVoiceWaveform();
    recording.addLevel(double.nan);
    recording.addLevel(double.infinity);
    expect(recording.encode(), isEmpty);
    for (var i = 0; i < 10; i++) {
      recording.addLevel(0);
    }
    expect(decodeVoiceWaveform(recording.encode()), List.filled(100, 0));
  });

  test(
    'long recordings retain both start and end after envelope compaction',
    () {
      final recording = RecordedVoiceWaveform();
      for (var i = 0; i < 30000; i++) {
        recording.addLevel(
          i < 1000
              ? 1
              : i > 29000
              ? .25
              : 0,
        );
      }
      final samples = decodeVoiceWaveform(recording.encode());
      expect(samples.length, 100);
      expect(samples.first, 31);
      expect(samples[50], 0);
      expect(samples.last, 16);
    },
  );

  test(
    'outgoing envelope survives request building, TDLib response and parsing',
    () {
      final recording = RecordedVoiceWaveform();
      for (final peak in [.1, .5, 1.0, .2]) {
        recording.addLevel(peak);
      }
      final waveform = recording.encode();
      final vm = ChatViewModel(
        chatId: 9,
        title: 'voice',
        markReadOnOpen: false,
      );
      addTearDown(vm.dispose);
      final request = vm.buildOutgoingForTesting({
        '@type': 'sendMessage',
        'chat_id': 9,
        'input_message_content': voiceNoteInput('/tmp/voice.ogg', 3, waveform),
      });
      final input = request['input_message_content'] as Map<String, dynamic>;
      final note = input['voice_note'] as Map<String, dynamic>;
      expect(note['@type'], 'inputVoiceNote');
      expect(note['waveform'], waveform);
      expect(note['duration'], 3);
      expect(note['voice_note'], {
        '@type': 'inputFileLocal',
        'path': '/tmp/voice.ogg',
      });
      final sent = TDParse.message({
        '@type': 'message',
        'id': 10,
        'chat_id': 9,
        'date': 1,
        'is_outgoing': true,
        'content': {
          '@type': 'messageVoiceNote',
          'voice_note': {'duration': 3, 'waveform': note['waveform']},
        },
      })!;
      expect(sent.isOutgoing, isTrue);
      expect(sent.voice!.waveform, decodeVoiceWaveform(waveform));
      expect(sent.voice!.waveform.toSet().length, greaterThan(1));
    },
  );

  test('interrupted preview retains the envelope for its later send', () {
    final store = PendingVoicePreviews();
    addTearDown(store.dispose);
    const scope = (slot: 0, clientId: 1, chatId: 9, topicId: 0);
    final waveform = encodeVoiceWaveform(List.generate(100, (i) => i % 32));
    store.save(
      scope,
      PendingVoicePreview('/tmp/voice.ogg', 3, waveform: waveform),
    );
    final preview = store.forScope(scope).single;
    expect(
      voiceNoteInput(
        preview.path,
        preview.duration,
        preview.waveform,
      )['voice_note']['waveform'],
      waveform,
    );
  });

  test(
    'native meter bridge reads peaks and tolerates an older native host',
    () async {
      const channel = MethodChannel('navo/voice_recorder');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'peakLevel');
        return .75;
      });
      expect(await DesktopVoiceRecorder.shared.peakLevel, .75);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw MissingPluginException(),
      );
      expect(await DesktopVoiceRecorder.shared.peakLevel, isNull);
    },
  );
}
