import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/message_bubble_chrome.dart';
import 'package:navo/chat/message_presentation.dart';
import 'package:navo/chat/voice_message_content.dart';
import 'package:navo/chat/voice_recognition_controller.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> voiceContent(Map<String, dynamic>? result) => {
  '@type': 'messageVoiceNote',
  'voice_note': {
    'duration': 9,
    'waveform': '4P8P', // Four packed samples: 0, 31, 31, 31.
    'speech_recognition_result': result,
  },
};

VoiceRecognitionController controller({
  VoiceQuery? query,
  bool premium = true,
  VoiceRecognitionResult initial = const VoiceRecognitionResult(),
}) => VoiceRecognitionController(
  chatId: 1,
  messageId: 2,
  initial: initial,
  query: (request) async => request['@type'] == 'getOption'
      ? {'@type': 'optionValueBoolean', 'value': premium}
      : (query ??
            (request) async => request['@type'] == 'getMessageProperties'
                ? {'can_recognize_speech': true}
                : {'@type': 'ok'})(request),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    final file = File('/System/Library/Fonts/Supplemental/Arial.ttf');
    if (await file.exists()) {
      final loader = FontLoader('VoiceReview');
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });

  test('decodes packed waveform, tolerates missing and corrupt bytes', () {
    expect(decodeVoiceWaveform('4P8P'), [0, 31, 31, 31]);
    expect(decodeVoiceWaveform(null), isEmpty);
    expect(decodeVoiceWaveform(''), isEmpty);
    expect(decodeVoiceWaveform('not base64!'), isEmpty);
    expect(decodeVoiceWaveform('AA=='), [0]);
    expect(voiceDurationString(9), '00:09');
    expect(voiceDurationString(65), '01:05');
  });

  test('parses all recognition states from message content', () {
    for (final entry in [
      (null, VoiceRecognitionStatus.none, ''),
      (
        {'@type': 'speechRecognitionResultPending', 'partial_text': 'Hello'},
        VoiceRecognitionStatus.pending,
        'Hello',
      ),
      (
        {'@type': 'speechRecognitionResultText', 'text': 'Hello world'},
        VoiceRecognitionStatus.text,
        'Hello world',
      ),
      (
        {
          '@type': 'speechRecognitionResultError',
          'error': {'message': 'MSG_VOICE_TOO_LONG'},
        },
        VoiceRecognitionStatus.error,
        '',
      ),
    ]) {
      final voice = TDParse.voiceAttachment(voiceContent(entry.$1))!;
      expect(voice.waveform, [0, 31, 31, 31]);
      expect(voice.recognition.status, entry.$2);
      expect(voice.recognition.text, entry.$3);
    }
  });

  test(
    'deduplicates requests and preserves update before command response',
    () async {
      final response = Completer<Map<String, dynamic>>();
      var commands = 0;
      final c = controller(
        query: (request) async {
          if (request['@type'] == 'getMessageProperties') {
            return {'can_recognize_speech': true};
          }
          commands++;
          return response.future;
        },
      );
      addTearDown(c.dispose);
      final first = c.recognize();
      final second = c.recognize();
      expect(identical(first, second), isTrue);
      await Future<void>.delayed(Duration.zero);
      c.accept(
        const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.text,
          text: 'Done',
        ),
      );
      expect(c.busy, isFalse);
      response.complete({'@type': 'ok'});
      await first;
      expect(commands, 1);
      expect(c.result.text, 'Done');
      expect(c.busy, isFalse);
      await c.recognize();
      expect(commands, 1);
    },
  );

  test(
    'acceptance is pending, only a result completes transcription',
    () async {
      final c = controller();
      addTearDown(c.dispose);
      await c.recognize();
      expect(c.result.status, VoiceRecognitionStatus.pending);
      expect(c.busy, isTrue);
      c.accept(
        const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.pending,
          text: 'Part',
        ),
      );
      expect(c.result.text, 'Part');
      c.accept(
        const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.text,
          text: 'Final',
        ),
      );
      expect(c.busy, isFalse);
    },
  );

  test('non Premium hides even existing errors and never submits', () async {
    var queries = 0;
    final c = controller(
      premium: false,
      initial: const VoiceRecognitionResult(
        status: VoiceRecognitionStatus.error,
        error: 'PREMIUM_ACCOUNT_REQUIRED',
      ),
      query: (_) async {
        queries++;
        return {'can_recognize_speech': true};
      },
    );
    addTearDown(c.dispose);
    await c.recognize();
    expect(c.showButton, isFalse);
    expect(c.isPremium, isFalse);
    expect(queries, 0);
  });

  test('permission denied never starts transcription', () async {
    var commands = 0;
    final c = controller(
      query: (request) async {
        if (request['@type'] != 'getMessageProperties') commands++;
        return {'can_recognize_speech': false};
      },
    );
    addTearDown(c.dispose);
    await c.recognize();
    expect(commands, 0);
    expect(c.showButton, isFalse);
    expect(c.busy, isFalse);
  });

  test(
    'failed permission and command can retry, with localized error categories',
    () async {
      var fail = true;
      final c = controller(
        query: (request) async {
          if (fail) throw TdError({'code': 429, 'message': 'FLOOD_WAIT_60'});
          if (request['@type'] == 'getOption') {
            return {'@type': 'optionValueBoolean', 'value': true};
          }
          return request['@type'] == 'getMessageProperties'
              ? {'can_recognize_speech': true}
              : {'@type': 'ok'};
        },
      );
      addTearDown(c.dispose);
      await c.recognize();
      expect(c.showButton, isTrue);
      expect(
        voiceRecognitionErrorKey(c.requestError!),
        'voiceTranscriptionLimit',
      );
      fail = false;
      await c.recognize();
      expect(c.busy, isTrue);
      expect(c.requestError, isNull);
      expect(
        voiceRecognitionErrorKey('MSG_VOICE_TOO_LONG'),
        'voiceTranscriptionTooLong',
      );
      expect(
        voiceRecognitionErrorKey('PREMIUM_ACCOUNT_REQUIRED'),
        'voiceTranscriptionPremium',
      );
      expect(
        voiceRecognitionErrorKey('METHOD_INVALID'),
        'voiceTranscriptionUnavailable',
      );
    },
  );

  test(
    'pooled presentations share requests; accounts and updates stay isolated',
    () async {
      final clients = <int>[];
      final td = TdClient.forTesting(
        clients: {0: 100, 1: 200},
        query: (request, client) async {
          clients.add(client);
          if (request['@type'] == 'getOption') {
            return {'@type': 'optionValueBoolean', 'value': true};
          }
          return request['@type'] == 'getMessageProperties'
              ? {'can_recognize_speech': true}
              : {'@type': 'ok'};
        },
      );
      VoiceRecognitionController acquire(int slot) =>
          VoiceRecognitionController.acquire(
            slot: slot,
            chatId: 1,
            messageId: 2,
            initial: const VoiceRecognitionResult(),
            tdClient: td,
          )!;
      final a = acquire(0);
      final duplicate = acquire(0);
      final b = acquire(1);
      expect(identical(a, duplicate), isTrue);
      expect(identical(a, b), isFalse);
      await a.recognize();
      expect(clients, [100, 100, 100]);
      td.activateForTesting(1);
      td.applyUpdateForTesting({
        '@client_id': 100,
        '@type': 'updateMessageContent',
        'chat_id': 1,
        'message_id': 2,
        'new_content': voiceContent({
          '@type': 'speechRecognitionResultText',
          'text': 'Account A',
        }),
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(a.result.text, 'Account A');
      expect(b.result.status, VoiceRecognitionStatus.none);
      td.applyUpdateForTesting({
        '@client_id': 100,
        '@type': 'updateOption',
        'name': 'is_premium',
        'value': {'@type': 'optionValueBoolean', 'value': false},
      });
      await Future<void>.delayed(Duration.zero);
      expect(a.isPremium, isFalse);
      expect(a.showButton, isFalse);
      VoiceRecognitionController.release(a);
      VoiceRecognitionController.release(duplicate);
      VoiceRecognitionController.release(b);
    },
  );

  test(
    'voice content update preserves partial and final text without a refetch',
    () {
      final vm = ChatViewModel(
        chatId: 1,
        title: 'Voice',
        markReadOnOpen: false,
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        '@type': 'messages',
        'total_count': 1,
        'messages': [
          {
            '@type': 'message',
            'id': 2,
            'chat_id': 1,
            'date': 1,
            'is_outgoing': false,
            'content': voiceContent(null),
          },
        ],
      });
      expect(vm.messages.single.voice!.duration, 9);
      for (final type in [
        'speechRecognitionResultPending',
        'speechRecognitionResultText',
      ]) {
        final before = vm.messages;
        vm.applyConversationUpdateForTesting({
          '@type': 'updateMessageContent',
          'chat_id': 1,
          'message_id': 2,
          'new_content': voiceContent({
            '@type': type,
            'partial_text': 'Part',
            'text': 'Final',
          }),
        });
        expect(identical(before, vm.messages), isFalse);
        expect(
          vm.messages.single.voice!.recognition.text,
          type == 'speechRecognitionResultPending' ? 'Part' : 'Final',
        );
      }
    },
  );

  testWidgets(
    'real bubble retains sender, quote and reactions with one metadata row',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      final message =
          ChatMessage(
              id: 2,
              chatId: 1,
              date: 1,
              isOutgoing: false,
              text: '',
              contentType: 'messageVoiceNote',
              voice: MessageVoice(file: null, duration: 9),
              replyToMessageId: 1,
            )
            ..senderName = 'Alice'
            ..replyToSender = 'Bob'
            ..replyToPreview = 'Quoted message'
            ..replyQuoteState = ReplyQuoteState.resolved
            ..reactions = [
              const MessageReaction(emoji: '👍', count: 2, chosen: false),
            ];
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 280,
                  child: MessageBubble(
                    message: message,
                    peerTitle: 'Chat',
                    isGroup: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alice'), findsOneWidget);
      expect(find.byKey(const ValueKey('reply-quote-2')), findsOneWidget);
      expect(find.text('Quoted message', findRichText: true), findsOneWidget);
      expect(find.byType(MessageMeta), findsOneWidget);
      expect(find.text('👍', findRichText: true), findsOneWidget);
      expect(find.text('00:09'), findsOneWidget);
      expect(find.byType(VoiceMessageContent), findsOneWidget);
      expect(tester.takeException(), isNull);
      theme.showMessageMetaIndicators = false;
      await tester.pumpAndSettle();
      expect(find.byType(MessageMeta), findsNothing);
      expect(find.text('00:09'), findsOneWidget);
      expect(find.text('👍', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  Widget app(
    VoiceRecognitionController c, {
    double width = 300,
    double scale = 1,
    Brightness brightness = Brightness.light,
    bool outgoing = false,
    GlobalKey? boundary,
    bool meta = true,
    bool playing = false,
    bool loading = false,
    Duration position = Duration.zero,
    VoidCallback? play,
    ValueChanged<double>? seek,
  }) {
    final palette = OutgoingBubblePalette.derive(
      const Color(0xff7858e8),
      brightness,
    );
    final accent = outgoing ? palette.primary : const Color(0xff7858e8);
    return MaterialApp(
      theme: ThemeData(brightness: brightness, fontFamily: 'VoiceReview'),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: SingleChildScrollView(
            child: Center(
              child: RepaintBoundary(
                key: boundary,
                child: Container(
                  width: width,
                  padding: const EdgeInsets.all(12),
                  decoration: messageBubbleDecoration(
                    outgoing: outgoing,
                    incomingColor: brightness == Brightness.light
                        ? Colors.white
                        : const Color(0xff25252b),
                    outgoingPalette: palette,
                    brightness: brightness,
                  ),
                  child: VoiceMessageContent(
                    voice: MessageVoice(
                      file: null,
                      duration: 9,
                      waveform: List.generate(
                        100,
                        (i) => [31, 30, 29, 28, 30, 16, 8, 25, 10, 20][i ~/ 10],
                      ),
                    ),
                    accountSlot: 0,
                    chatId: 1,
                    messageId: 2,
                    accent: accent,
                    secondary: outgoing ? palette.secondary : Colors.grey,
                    track: Colors.grey.shade400,
                    controller: c,
                    playing: playing,
                    loading: loading,
                    position: position,
                    onPlay: play ?? () {},
                    onSeek: seek ?? (_) {},
                    metadata: meta
                        ? const Text(
                            '09:15',
                            style: TextStyle(color: Colors.grey, fontSize: 12),
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'non Premium hides conversion, errors and retry; downgrade hides expanded text',
    (tester) async {
      final nonPremium = controller(
        premium: false,
        initial: const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.error,
          error: 'PREMIUM_ACCOUNT_REQUIRED',
        ),
      );
      addTearDown(nonPremium.dispose);
      await tester.pumpWidget(app(nonPremium));
      await tester.pumpAndSettle();
      expect(find.text('→A'), findsNothing);
      expect(
        find.text(AppStrings.t('voiceTranscriptionPremium')),
        findsNothing,
      );
      expect(find.text(AppStrings.t('voiceTranscriptionRetry')), findsNothing);
      final premium = controller(
        initial: const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.text,
          text: 'Saved transcript',
        ),
      );
      addTearDown(premium.dispose);
      await tester.pumpWidget(app(premium));
      await tester.pumpAndSettle();
      await tester.tap(find.text('→A'));
      await tester.pumpAndSettle();
      expect(find.text('Saved transcript'), findsOneWidget);
      premium.setPremium(false);
      await tester.pumpAndSettle();
      expect(find.text('Saved transcript'), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
      expect(find.text('09:15'), findsOneWidget);
    },
  );

  testWidgets(
    'play, waveform tap and drag, expand, partial text, collapse and reopen',
    (tester) async {
      final c = controller();
      addTearDown(c.dispose);
      var plays = 0;
      final seeks = <double>[];
      await tester.pumpWidget(app(c, play: () => plays++, seek: seeks.add));
      await tester.pumpAndSettle();
      expect(find.text('00:09'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      expect(plays, 1);
      final wave = find.byType(VoiceWaveform);
      await tester.tapAt(
        tester.getTopLeft(wave) + Offset(tester.getSize(wave).width * .5, 18),
      );
      expect(seeks.last, closeTo(.5, .02));
      await tester.drag(wave, const Offset(500, 0));
      expect(seeks.last, 1);
      await tester.tap(find.text('→A'));
      await tester.pump();
      c.accept(
        const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.pending,
          text: 'Partial',
        ),
      );
      await tester.pump();
      expect(find.text('Partial'), findsOneWidget);
      c.accept(
        const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.text,
          text: 'Final text',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text('09:15'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
      await tester.pumpAndSettle();
      expect(find.text('Final text'), findsNothing);
      await tester.tap(find.text('→A'));
      await tester.pumpAndSettle();
      expect(find.text('Final text'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'permission query failure shows retry and starts only after tap',
    (tester) async {
      var fail = true;
      var commands = 0;
      final c = controller(
        query: (request) async {
          if (request['@type'] == 'getMessageProperties') {
            if (fail) throw StateError('offline');
            return {'can_recognize_speech': true};
          }
          commands++;
          return {'@type': 'ok'};
        },
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(app(c));
      await tester.pumpAndSettle();
      expect(commands, 0);
      await tester.tap(find.text('→A'));
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t('voiceTranscriptionFailed')),
        findsOneWidget,
      );
      fail = false;
      await tester.tap(find.text(AppStrings.t('voiceTranscriptionRetry')));
      await tester.pump();
      expect(commands, 1);
      c.accept(
        const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.error,
          error: 'MSG_VOICE_TOO_LONG',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t('voiceTranscriptionTooLong')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'playback state shows pause, current time and loading indicator',
    (tester) async {
      final c = controller();
      addTearDown(c.dispose);
      await tester.pumpWidget(
        app(c, playing: true, position: const Duration(seconds: 4)),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.text('00:04'), findsOneWidget);
      await tester.pumpWidget(app(c, loading: true));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final brightness in Brightness.values) {
    for (final outgoing in [false, true]) {
      testWidgets(
        'visual $brightness outgoing=$outgoing, narrow large text and hidden meta',
        (tester) async {
          final c = controller(
            initial: VoiceRecognitionResult(
              status: VoiceRecognitionStatus.text,
              text: List.filled(
                8,
                'A longer transcription for layout review.',
              ).join(' '),
            ),
          );
          addTearDown(c.dispose);
          final boundary = GlobalKey();
          await tester.pumpWidget(
            app(
              c,
              brightness: brightness,
              outgoing: outgoing,
              boundary: boundary,
            ),
          );
          await tester.pumpAndSettle();
          await tester.runAsync(() async {
            final render =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await render.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            final file = File(
              'build/voice_review/${brightness.name}_${outgoing ? 'outgoing' : 'incoming'}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(data!.buffer.asUint8List());
            image.dispose();
          });
          await tester.pumpWidget(
            app(
              c,
              width: 220,
              scale: 2,
              brightness: brightness,
              outgoing: outgoing,
              meta: false,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('09:15'), findsNothing);
          await tester.tap(find.text('→A'));
          await tester.pumpAndSettle();
          expect(find.byType(SelectableText), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
