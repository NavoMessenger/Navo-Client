import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/tdlib/service_message_event.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Every pinned MessageContent constructor must have a known presentation.
// A new constructor or formattedText field requires a deliberate review.
const templates = {
  'body': {
    'messageText',
    'messageRichMessage',
    'messageWidget',
    'messageGame',
    'messageStory',
  },
  'attachment': {
    'messagePhoto',
    'messageVideo',
    'messageAnimation',
    'messageAudio',
    'messageDocument',
    'messageVoiceNote',
    'messageVideoNote',
  },
  'commerce': {
    'messageInvoice',
    'messagePaidMedia',
    'messageTonWalletTransfer',
    'messageTonConnectRequest',
  },
  'location': {'messageLocation', 'messageLiveLocation', 'messageVenue'},
  'identity': {'messageContact', 'messageCall'},
  'sticker': {
    'messageSticker',
    'messageAnimatedEmoji',
    'messageDice',
    'messageStakeDice',
  },
  'interactive': {'messagePoll', 'messageChecklist'},
  'gift': {
    'messageGiftedPremium',
    'messagePremiumGiftCode',
    'messageGiftedStars',
    'messageGiftedGrams',
    'messageGift',
    'messageUpgradedGift',
    'messageRefundedUpgradedGift',
  },
  'fallback': {'messageUnsupported'},
};
const captionTypes = {
  'messageAnimation',
  'messageAudio',
  'messageDocument',
  'messagePaidMedia',
  'messagePhoto',
  'messageVideo',
  'messageVoiceNote',
  'messageWidget',
};
const giftTypes = {
  'messageGiftedPremium',
  'messagePremiumGiftCode',
  'messageGift',
  'messageUpgradedGift',
};
const optionTypes = {'messagePollOptionAdded', 'messagePollOptionDeleted'};
const rich = {
  '@type': 'formattedText',
  'text': '  🀄 https://t.me/m/example',
  'entities': [
    {
      'offset': 2,
      'length': 2,
      'type': {
        '@type': 'textEntityTypeCustomEmoji',
        'custom_emoji_id': '8999999999999999111',
      },
    },
    {
      'offset': 5,
      'length': 22,
      'type': {'@type': 'textEntityTypeUrl'},
    },
  ],
};
ChatMessage parse(Map<String, dynamic> c) =>
    TDParse.message({'id': 1, 'chat_id': 2, 'date': 123, 'content': c})!;
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final schema =
      jsonDecode(
            File('tool/tdlib_schema.json').readAsStringSync(),
          )['constructors']
          as Map<String, dynamic>;
  final types = Map.fromEntries(
    schema.entries.where((e) => e.value['result'] == 'MessageContent'),
  );
  test(
    'message presentation inventory matches TDLib, including regular giveaway cards',
    () {
      final ordinary = templates.values.expand((v) => v).toList();
      final all = [...ordinary, ...ServiceMessageEvent.labels.keys];
      expect(all.length, all.toSet().length);
      expect(all, unorderedEquals(types.keys));
      for (final type in types.keys) {
        final c = {'@type': type};
        final message = parse(c);
        expect(message.contentType, type, reason: type);
        final event = ServiceMessageEvent.labels.containsKey(type);
        expect(message.serviceEvent?.type, event ? type : null, reason: type);
        expect(
          message.isService,
          event && !ServiceMessageEvent.normalCardTypes.contains(type),
          reason: type,
        );
        final preview = TDParse.messageText(c);
        expect(preview, isNot(contains(type)), reason: type);
        if (event) expect(preview.trim(), isNotEmpty, reason: type);
      }
    },
  );
  test(
    'direct formattedText fields have exact UTF-16 spans in their own payload',
    () {
      final fields = <String, String>{
        for (final item in types.entries)
          for (final f in (item.value['fields'] as Map).entries)
            if (f.value == 'formattedText') item.key: f.key as String,
      };
      expect(fields, {
        'messageText': 'text',
        'messagePoll': 'description',
        'messageInvoice': 'paid_media_caption',
        for (final t in captionTypes) t: 'caption',
        for (final t in {...giftTypes, ...optionTypes}) t: 'text',
      });
      for (final entry in fields.entries) {
        final type = entry.key;
        final c = <String, dynamic>{
          '@type': type,
          entry.value: rich,
          if (type == 'messagePoll')
            'poll': {
              'question': {'text': 'Q'},
              'options': [],
            },
        };
        final before = jsonEncode(c);
        final m = parse(c);
        final (text, entities) = switch (type) {
          'messagePoll' => (m.poll!.description, m.poll!.descriptionEntities),
          'messageInvoice' => (
            m.product!.blocks.single.text,
            m.product!.blocks.single.entities,
          ),
          _ when giftTypes.contains(type) => (
            m.gift!.text,
            m.gift!.textEntities,
          ),
          _ when optionTypes.contains(type) => (
            m.richBlocks.single.text,
            m.richBlocks.single.entities,
          ),
          _ => (m.text, m.textEntities),
        };
        expect(text, rich['text'], reason: type);
        expect(entities.first.customEmojiId, 8999999999999999111, reason: type);
        expect(
          text.substring(
            entities.last.offset,
            entities.last.offset + entities.last.length,
          ),
          'https://t.me/m/example',
          reason: type,
        );
        expect(jsonEncode(c), before, reason: type);
        if (captionTypes.contains(type)) {
          expect(m.captionText, rich['text'], reason: type);
          expect(TDParse.messageText(c), rich['text'], reason: type);
          expect(parse({'@type': type}).captionText, isEmpty, reason: type);
        }
      }
    },
  );
  testWidgets(
    'all pinned constructors build a narrow chat row without layout errors',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await t.binding.setSurfaceSize(const Size(320, 1080));
      addTearDown(() => t.binding.setSurfaceSize(null));
      for (final type in types.keys) {
        final content = <String, dynamic>{
          '@type': type,
          if (captionTypes.contains(type)) 'caption': rich,
          if (type == 'messageText' ||
              giftTypes.contains(type) ||
              optionTypes.contains(type))
            'text': rich,
          ...switch (type) {
            'messageChecklist' => {
              'list': {
                'title': rich,
                'tasks': [
                  {'id': 1, 'text': rich},
                ],
              },
            },
            'messagePoll' => {
              'poll': {
                'question': rich,
                'options': [
                  {'text': rich},
                  {'text': rich},
                ],
              },
            },
            'messageGame' => {
              'game': {'title': 'Game', 'text': rich},
            },
            'messageCall' => {'duration': 67, 'is_video': true},
            'messageDice' => {'emoji': '🎲', 'value': 3},
            'messageAnimatedEmoji' => {'emoji': '👍'},
            'messageContact' => {
              'contact': {'first_name': 'Navo', 'phone_number': '15555550101'},
            },
            'messageVoiceNote' => {
              'voice_note': {'duration': 33},
            },
            'messageDocument' => {
              'document': {'file_name': 'Report.pdf'},
            },
            'messageAudio' => {
              'audio': {
                'title': 'Track',
                'performer': 'Artist',
                'duration': 123,
              },
            },
            'messagePaidMedia' => {
              'star_count': 53,
              'media': [
                {'@type': 'paidMediaPreview'},
              ],
            },
            'messageInvoice' => {
              'product_info': {'title': 'Invoice', 'description': rich},
              'currency': 'XTR',
              'total_amount': 10,
            },
            'messageLocation' || 'messageLiveLocation' => {
              'location': {'latitude': 0.5, 'longitude': 1.6},
            },
            'messageVenue' => {
              'venue': {
                'title': 'Venue',
                'address': 'Here',
                'location': {'latitude': 0.5, 'longitude': 1.6},
              },
            },
            'messageChecklistTasksAdded' => {
              'tasks': [
                {'id': 1, 'text': rich},
              ],
            },
            _ => const <String, dynamic>{},
          },
        };
        final message = parse(content);
        await t.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(extensions: [AppColors.light]),
              home: Scaffold(
                body: MessageBubble(
                  key: ValueKey(type),
                  message: message,
                  peerTitle: 'Group',
                  isGroup: true,
                  animationsActive: false,
                ),
              ),
            ),
          ),
        );
        await t.pump();
        expect(t.takeException(), isNull, reason: type);
        expect(
          t.getSize(find.byKey(ValueKey(type))).height,
          greaterThan(0),
          reason: type,
        );
      }
      await t.pumpWidget(const SizedBox());
    },
  );
}
