import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_picker_search.dart';
import 'package:navo/chat/chat_view_model.dart'
    show buildComposerInputMessageText;
import 'package:navo/chat/emoji_text_controller.dart';
import 'package:navo/chat/message_text_selection.dart';
import 'package:navo/chat/telegram_link_parser.dart';
import 'package:navo/chat/telegram_url.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test(
    'search accepts aliases and public URLs but never scans a foreign URL for embedded names',
    () {
      for (final value in [
        'Alias',
        '@Alias',
        'https://navo.social/Alias',
        't.me/Alias',
      ]) {
        expect(publicUsernameQuery(value), 'Alias');
      }
      expect(
        publicUsernameQuery('https://other.test/navo.social/Alias'),
        isNull,
      );
      expect(publicUsernameQuery('https://navo.social/+private'), isNull);
      expect(
        publicUsernameQuery('https://navo.social/proxy?server=example'),
        isNull,
      );
    },
  );
  test(
    'new and edited outgoing messages preserve text and formatted links',
    () {
      const raw = '😀 @Alice t.me/channel/9 https://navo.social/me 点击';
      const target = 'https://t.me/ExampleBot?start=a%2Bb';
      final composer = EmojiTextEditingController()..text = raw;
      addTearDown(composer.dispose);
      expect(composer.toFormatted().$1, raw);
      composer.applyTextUrl(
        TelegramUrl.normalize(target)!,
        start: raw.indexOf('点击'),
        end: raw.length,
      );
      final (sent, entities) = composer.toFormatted();
      expect(sent, raw);
      expect(entities.single['type']['url'], target);
      expect(entities.single['offset'], raw.indexOf('点击'));
      composer.loadFormattedText(sent, entities);
      final (edited, restored) = composer.toFormatted();
      expect(edited, raw);
      expect(restored, entities);
      final input = buildComposerInputMessageText(
        text: edited,
        entities: restored,
      );
      expect(input['text']['text'], raw);
      expect(input['text']['entities'].single['type']['url'], target);
    },
  );
  test('social links keep Telegram destinations and query bytes', () {
    for (final path in [
      'NavoMessenger',
      'group_name/123?thread=2',
      'mybot?start=abc%2Bdef',
      'mybot?start=navo_install_abc',
      '+abc123',
      'c/123/456',
      'bg/wall',
      's/news/8',
    ]) {
      final url = 'https://navo.social/$path';
      expect(TelegramUrl.normalize('https://t.me/$path'), 'https://t.me/$path');
      expect(
        TelegramLinkParser.parse(url)?.normalizedUrl,
        'https://t.me/$path',
      );
      expect(TelegramUrl.normalize(url), url);
    }
    expect(pickerQuery('navo.social/alice'), 'alice');
  });
  test('reject lookalikes and reserved routes for in-app navigation', () {
    for (final source in [
      'https://navo.social.evil.test/user',
      'https://x@navo.social/user',
      'https://navo.social/proxy?server=x',
      'https://navo.social:8888/user',
      'https://navo.social/_navo/apk',
    ]) {
      expect(TelegramLinkParser.parse(source), isNull);
    }
  });
  test(
    'formatting preserves user URLs without internal navigation transforms',
    () {
      for (final raw in [
        'https://t.me/Alice?start=b%2Bc#Part',
        'http://telegram.me/User',
        'https://telegram.dog/Channel/8',
        'https://navo.social/News/44',
        'tg://resolve?domain=Example&post=5',
        'https://example.org/redirect?link=https://t.me/foo',
      ]) {
        expect(TelegramUrl.normalize(raw), raw);
      }
      expect(
        TelegramUrl.normalize('navo.social/Example'),
        'https://navo.social/Example',
      );
    },
  );

  test('selection uses original UTF-16 offsets and real link targets', () {
    const raw = '😀 @Alice t.me/news https://navo.social/News';
    const entities = [
      MessageTextEntity(offset: 3, length: 6, type: 'textEntityTypeMention'),
      MessageTextEntity(
        offset: 10,
        length: 9,
        type: 'textEntityTypeTextUrl',
        url: 'https://t.me/actual?start=abc%2Bdef',
      ),
    ];
    final result = messageTextSelection(raw, entities, 0, raw.length);
    expect(result.text, raw);
    expect(result.linkTargets, [
      'https://t.me/Alice',
      'https://t.me/actual?start=abc%2Bdef',
      'https://navo.social/News',
    ]);
    expect(messageTextSelection(raw, entities, 3, 9).text, '@Alice');
  });
}
