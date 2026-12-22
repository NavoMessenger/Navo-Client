import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/custom_emoji.dart';
import 'package:navo/chat/inline_emoji_paragraph.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/message_forward_header.dart';
import 'package:navo/chat/message_optimistic.dart';
import 'package:navo/chat/message_presentation.dart';
import 'package:navo/chat/message_text_content.dart';
import 'package:navo/chat/telegram_rich_text.dart';
import 'package:navo/chat/voice_message_content.dart';
import 'package:navo/components/photo_avatar.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const source = 'https://t.me/m/example';
Map<String, dynamic> rich(int id, [String suffix = '']) => {
  '@type': 'formattedText',
  'text': '🀄$suffix',
  'entities': [
    {
      'offset': 0,
      'length': 2,
      'type': {'@type': 'textEntityTypeCustomEmoji', 'custom_emoji_id': '$id'},
    },
    if (suffix.contains(source))
      {
        'offset': 3,
        'length': source.length,
        'type': {'@type': 'textEntityTypeUrl'},
      },
  ],
};
Map<String, dynamic> checklist() => {
  '@type': 'messageChecklist',
  'list': {
    'title': rich(101),
    'others_can_mark_tasks_as_done': true,
    'can_mark_tasks_as_done': true,
    'tasks': [
      for (var i = 1; i <= 5; i++)
        {
          'id': i * 10,
          'text': rich(101 + i, i == 5 ? ' $source' : ' item $i'),
          'completion_date': i == 1 ? 22 : 0,
        },
    ],
  },
};
Map<String, dynamic> poll() => {
  '@type': 'messagePoll',
  'description': rich(205, ' description'),
  'poll': {
    'question': rich(201, ' question'),
    'options': [
      for (var i = 0; i < 2; i++)
        {
          'id': 'opt$i',
          'text': rich(202 + i, ' option $i'),
          'is_chosen': false,
          'vote_percentage': i == 1 ? 67 : 33,
          'voter_count': 1,
        },
    ],
    'option_order': [1, 0],
    'total_voter_count': 2,
    'allows_multiple_answers': true,
    'can_see_results': true,
    'type': {'@type': 'pollTypeRegular'},
  },
};
ChatMessage parse(
  Map<String, dynamic> content, {
  Map<String, dynamic>? reply,
}) => TDParse.message({
  '@type': 'message',
  'id': 42,
  'date': 12345,
  'chat_id': 88,
  'content': content,
  if (reply != null)
    'reply_to': {'@type': 'messageReplyToMessage', 'message_id': 41, ...reply},
})!;
Future<void> bubble(
  WidgetTester t,
  ChatMessage message, {
  void Function(ChatMessage, int, bool)? toggle,
  void Function(ChatMessage, List<int>)? vote,
  double width = 500,
  double scale = 1,
  bool dark = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);
  await t.binding.setSurfaceSize(Size(width, 1300));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          extensions: [dark ? AppColors.dark : AppColors.light],
        ),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 1300),
              textScaler: TextScaler.linear(scale),
            ),
            child: MessageBubble(
              message: message,
              peerTitle: 'Group',
              isGroup: true,
              animationsActive: false,
              onToggleChecklistTask: toggle,
              onVotePoll: vote,
            ),
          ),
        ),
      ),
    ),
  );
  await t.pump();
}

List<TelegramRichText> parts(WidgetTester t) => t
    .widgetList<TelegramRichText>(find.byType(TelegramRichText))
    .where((p) => p.entities.isNotEmpty)
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'preview preserves the badge prefix, masks spoilers and ignores blocked text',
    () {
      final msg = parse(checklist());
      const style = TextStyle(fontSize: 14);
      final preview = messagePreviewSpan('Badge 🀄', style: style, source: msg);
      expect(preview.toPlainText(), 'Badge \uFFFC');
      final emoji =
          (preview.children!.last as WidgetSpan).child as CustomEmojiView;
      expect(emoji.id, 101);
      expect(emoji.static, isTrue);
      expect(
        messagePreviewSpan('Blocked', style: style, source: msg).children,
        isNull,
      );
      msg.textEntities = [
        const MessageTextEntity(
          type: 'textEntityTypeSpoiler',
          offset: 0,
          length: 2,
        ),
        ...msg.textEntities,
      ];
      expect(
        messagePreviewSpan(msg.text, style: style, source: msg).toPlainText(),
        '••••',
      );
    },
  );
  testWidgets(
    'quiz hides unreleased results and renders explanation with exact entities',
    (t) async {
      final raw = poll();
      raw['poll']['type'] = {
        '@type': 'pollTypeQuiz',
        'correct_option_ids': [0],
        'explanation': rich(999, ' details'),
      };
      raw['poll']['can_see_results'] = false;
      await bubble(t, parse(raw));
      expect(parts(t).length, 4);
      expect(find.text('67%'), findsNothing);
      raw['poll']['can_see_results'] = true;
      await bubble(t, parse(raw));
      expect(parts(t).last.entities.first.customEmojiId, 999);
      expect(find.text('67%'), findsOneWidget);
    },
  );
  testWidgets(
    'forwarded checklist keeps title, five emoji runs, original URL and progress below tasks',
    (t) async {
      final c = checklist();
      final before = jsonEncode(c);
      final msg = TDParse.message({
        'id': 42,
        'date': 12345,
        'chat_id': 88,
        'content': c,
        'forward_info': {
          'origin': {
            '@type': 'messageOriginHiddenUser',
            'sender_name': 'Origin',
          },
        },
      })!;
      final toggles = <int>[];
      await bubble(
        t,
        msg,
        toggle: (_, id, _) => toggles.add(id),
        width: 320,
        scale: 1.35,
        dark: true,
      );
      expect(find.byType(MessageForwardHeader), findsOneWidget);
      final spans = parts(t);
      expect(spans.map((s) => s.entities.first.customEmojiId), [
        101,
        102,
        103,
        104,
        105,
        106,
      ]);
      expect(find.byType(InlineEmojiParagraph), findsWidgets);
      expect(spans.last.text, '🀄 $source');
      expect(spans.last.entities.last.offset, 3);
      expect(spans.every((e) => !e.animationsActive), isTrue);
      expect(find.byIcon(Icons.check_box_outline_blank_rounded), findsNothing);
      final progress = find.byKey(const ValueKey('checklist-progress'));
      expect(
        t.getTopLeft(progress).dy,
        greaterThanOrEqualTo(
          t.getBottomLeft(find.byType(TelegramRichText).last).dy,
        ),
      );
      await t.tap(find.byKey(const ValueKey(('checklist-task', 20))));
      expect(toggles, isEmpty);
      expect(jsonEncode(c), before);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('task action uses its original ID and honors pending state', (
    t,
  ) async {
    final msg = parse(checklist());
    msg.checklist!.tasks.first.updating = true;
    final calls = <(int, bool)>[];
    await bubble(t, msg, toggle: (_, id, value) => calls.add((id, value)));
    for (final id in [10, 20]) {
      await t.tap(find.byKey(ValueKey(('checklist-task', id))));
    }
    expect(calls, [(20, true)]);
    expect(msg.textEntities.single.customEmojiId, 101);
  });
  testWidgets(
    'poll question, option order and description keep their own UTF-16 entities after voting',
    (t) async {
      final msg = parse(poll());
      expect(msg.poll!.allowMultipleAnswers, true);
      final calls = <List<int>>[];
      await bubble(t, msg, vote: (_, ids) => calls.add(ids));
      expect(parts(t).map((v) => v.entities.first.customEmojiId), [
        201,
        205,
        203,
        202,
      ]);
      expect(find.text('67%'), findsOneWidget);
      await t.tap(find.byType(TelegramRichText).at(2));
      await t.pump();
      expect(calls, isEmpty);
      await t.tap(find.byKey(const ValueKey('poll-submit')));
      expect(calls, [
        [1],
      ]);
      msg.poll = optimisticPollAnswer(msg.poll!, [1]);
      await bubble(t, msg);
      expect(parts(t).map((v) => v.entities.first.customEmojiId), [
        201,
        205,
        203,
        202,
      ]);
    },
  );
  testWidgets('one-shot multiselect submits canonical indices together', (
    t,
  ) async {
    final raw = poll();
    raw['poll']['allows_revoting'] = false;
    final calls = <List<int>>[];
    final msg = parse(raw);
    await bubble(t, msg, vote: (_, ids) => calls.add(ids));
    for (final i in [2, 3]) {
      await t.tap(find.byType(TelegramRichText).at(i));
      await t.pump();
    }
    expect(calls, isEmpty);
    await t.tap(find.byKey(const ValueKey('poll-submit')));
    expect(calls, [
      [0, 1],
    ]);
    msg.poll = optimisticPollAnswer(msg.poll!, [0, 1]);
    await bubble(t, msg, vote: (_, ids) => calls.add(ids));
    expect(find.byKey(const ValueKey('poll-submit')), findsNothing);
  });
  testWidgets(
    'voice note with a caption keeps the player and a single timestamp',
    (t) async {
      final msg = parse({
        '@type': 'messageVoiceNote',
        'caption': rich(321, ' caption'),
        'voice_note': {'duration': 3},
      })..forwardOrigin = 'Voice';
      await bubble(t, msg);
      expect(find.byType(VoiceMessageContent), findsOneWidget);
      expect(find.byType(MessageForwardHeader), findsOneWidget);
      expect(find.byType(MessageMeta), findsOneWidget);
      expect(
        t
            .widget<MessageTextContent>(find.byType(MessageTextContent))
            .entities
            .first
            .customEmojiId,
        321,
      );
    },
  );
  testWidgets(
    'photo caption moves above the same image without duplicating metadata',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('navo-format-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/poster.png')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZlS8AAAAASUVORK5CYII=',
          ),
        );
      for (final above in [true, false]) {
        final msg =
            parse({
                '@type': 'messagePhoto',
                'caption': rich(431, ' photo'),
                'show_caption_above_media': above,
              })
              ..image = TdFileRef(id: 123, localPath: file.path)
              ..imageWidth = 200
              ..imageHeight = 140;
        await bubble(t, msg);
        final text = find.byType(MessageTextContent);
        final photo = find.byType(TDImage);
        expect(t.getTopLeft(text).dy < t.getTopLeft(photo).dy, above);
        expect(find.byType(MessageMeta), findsOneWidget);
        expect(t.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'service actions keep rich option and checklist text exactly once',
    (t) async {
      for (final content in [
        {'@type': 'messagePollOptionDeleted', 'text': rich(601)},
        {
          '@type': 'messageChecklistTasksAdded',
          'tasks': [
            {'id': 10, 'text': rich(601)},
          ],
        },
      ]) {
        await bubble(t, parse(content));
        expect(parts(t).single.entities.first.customEmojiId, 601);
      }
    },
  );
  testWidgets('gift text keeps leading spaces and custom emoji offsets', (
    t,
  ) async {
    final msg = parse({
      '@type': 'messageGiftedPremium',
      'month_count': 3,
      'text': {
        'text': '  🀄',
        'entities': [
          {
            'offset': 2,
            'length': 2,
            'type': {
              '@type': 'textEntityTypeCustomEmoji',
              'custom_emoji_id': '612',
            },
          },
        ],
      },
    });
    await bubble(t, msg);
    expect(parts(t).single.text, '  🀄');
    expect(parts(t).single.entities.single.offset, 2);
    expect(find.byType(MessageMeta), findsOneWidget);
  });
  testWidgets(
    'invoice renders title, formatted details, caption and total once',
    (t) async {
      final msg = parse({
        '@type': 'messageInvoice',
        'product_info': {'title': 'Product', 'description': rich(701)},
        'currency': 'XTR',
        'total_amount': 12,
        'paid_media_caption': rich(702),
        'paid_media': {'@type': 'paidMediaPreview'},
      });
      await bubble(t, msg);
      expect(find.text('Product'), findsOneWidget);
      expect(find.text('⭐ 12'), findsOneWidget);
      expect(parts(t).map((v) => v.entities.first.customEmojiId), [701, 702]);
      expect(find.byType(MessageMeta), findsOneWidget);
    },
  );
  test(
    'inline task and poll replies select exact item, preserving manual quotes',
    () {
      for (final (content, ref, id) in [
        (checklist(), {'checklist_task_id': 50}, 106),
        (poll(), {'poll_option_id': 'opt1'}, 203),
      ]) {
        final r = {'content': content, ...ref};
        final m = parse({'@type': 'messageText', 'text': rich(1)}, reply: r);
        expect(m.replyToEntities.first.customEmojiId, id);
        final manual = parse(
          checklist(),
          reply: {
            ...r,
            'quote': {'is_manual': true, 'text': rich(88)},
          },
        );
        expect(manual.replyToEntities.single.customEmojiId, 88);
      }
    },
  );
  test(
    'reply refresh never pastes old emoji over another task or changed quote',
    () {
      final previous = parse(
        poll(),
        reply: {'content': checklist(), 'checklist_task_id': 10},
      );
      final updated = parse(poll(), reply: {'checklist_task_id': 20});
      updated.mergeReplyQuoteSnapshotFrom(previous);
      expect(updated.replyToEntities, isEmpty);
      expect(updated.replyToPreview, isNull);
      final manual = parse(
        poll(),
        reply: {
          'checklist_task_id': 10,
          'quote': {
            'is_manual': true,
            'text': {'text': 'Different'},
          },
        },
      );
      manual.mergeReplyQuoteSnapshotFrom(previous);
      expect(manual.replyToPreview, 'Different');
      expect(manual.replyToEntities, isEmpty);
    },
  );
  testWidgets(
    'adjacent emoji sharing the same fallback glyph keep distinct IDs and wrap before the footer',
    (t) async {
      final data = checklist();
      final tasks = data['list']['tasks'] as List;
      final field = tasks.last['text'] as Map<String, dynamic>;
      final ids = List.generate(8, (i) => 10001 + i);
      field['text'] = '${'🀄' * ids.length} $source';
      field['entities'] = [
        for (final (index, id) in ids.indexed)
          {
            'offset': 2 * index,
            'length': 2,
            'type': {
              '@type': 'textEntityTypeCustomEmoji',
              'custom_emoji_id': '$id',
            },
          },
        {
          'offset': 2 * ids.length + 1,
          'length': source.length,
          'type': {'@type': 'textEntityTypeUrl'},
        },
      ];
      final message = parse(data);
      for (final width in [488.0, 328.0]) {
        await bubble(
          t,
          message,
          width: width,
          scale: width < 400 ? 1.3 : 1,
          dark: width < 400,
        );
        final last = find.byType(InlineEmojiParagraph).last;
        final occurrences = t.widget<InlineEmojiParagraph>(last).occurrences;
        expect(occurrences.map((o) => o.customEmojiId), orderedEquals(ids));
        final progress = t.getRect(
          find.byKey(const ValueKey('checklist-progress')),
        );
        expect(t.getRect(last).bottom, lessThanOrEqualTo(progress.top));
        expect(progress.overlaps(t.getRect(find.byType(MessageMeta))), isFalse);
        expect(t.takeException(), isNull);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
