import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_picker_search.dart';
import 'package:navo/chat/message_text_selection.dart';
import 'package:navo/chat/navo_links.dart';
import 'package:navo/chat/telegram_link_parser.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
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
      expect(NavoLinks.share('https://t.me/$path'), url);
      expect(
        TelegramLinkParser.parse(url)?.normalizedUrl,
        'https://t.me/$path',
      );
      expect(NavoLinks.share(url), url);
    }
    expect(pickerQuery('navo.social/alice'), 'alice');
    expect(NavoLinks.share('@Alice'), 'https://navo.social/Alice');
    expect(
      NavoLinks.display('联系@Alice 或 t.me/bob。'),
      '联系navo.social/Alice 或 navo.social/bob。',
    );
  });
  test(
    'leave email, commands, unrelated hosts, login and proxy URLs alone',
    () {
      for (final source in [
        'alice@example.org',
        '/start@mybot',
        'https://site.test/t.me/name',
        't.me/proxy?server=host&secret=abc',
        'https://t.me/login/123',
        'user@t.me/abc',
        'https://t.me/mybot?start=plusbuy_token',
        'https://not.me/abc',
      ]) {
        expect(NavoLinks.display(source), source);
      }
      for (final source in [
        'https://navo.social.evil.test/user',
        'https://x@navo.social/user',
        'https://navo.social/proxy?server=x',
        'https://navo.social:8888/user',
        'https://navo.social/_navo/apk',
      ]) {
        expect(TelegramLinkParser.parse(source), isNull);
      }
    },
  );
  test(
    'UTF-16 selection, nested styles, code and custom emoji survive expansion',
    () {
      const raw = '😀 @Alice @code 💎';
      final entities = [
        const MessageTextEntity(
          offset: 3,
          length: 6,
          type: 'textEntityTypeMention',
        ),
        const MessageTextEntity(
          offset: 4,
          length: 5,
          type: 'textEntityTypeBold',
        ),
        const MessageTextEntity(
          offset: 10,
          length: 5,
          type: 'textEntityTypeCode',
        ),
        const MessageTextEntity(
          offset: 16,
          length: 2,
          type: 'textEntityTypeCustomEmoji',
          customEmojiId: 17,
        ),
      ];
      final (text, mapped) = NavoLinks.project(raw, entities);
      expect(text, '😀 navo.social/Alice @code 💎');
      expect(mapped.map((e) => text.substring(e.offset, e.end)), [
        'navo.social/Alice',
        'Alice',
        '@code',
        '💎',
      ]);
      expect(mapped.last.customEmojiId, 17);
      expect(messageTextSelection(text, mapped, 4, 7).linkTargets, [
        'https://navo.social/Alice',
      ]);
      expect(entities.first.offset, 3);
    },
  );
}
