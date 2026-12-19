import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/channel_link.dart';
import 'package:navo/chat/telegram_link_parser.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  const id = 4436638001;
  const chatId = -1004436638001;
  const chat = {'@type': 'chat', 'id': chatId};
  final unknown = TdError({'code': 400, 'message': 'Chat info not found'});

  for (final host in ['t.me', 'navo.social', 'telegram.me']) {
    test('follow button opens $host numeric channel without a post', () async {
      final rows = TDParse.messageButtonRows({
        '@type': 'replyMarkupInlineKeyboard',
        'rows': [
          [
            {
              '@type': 'inlineKeyboardButton',
              'text': '🔗 点击关注频道',
              'type': {
                '@type': 'inlineKeyboardButtonTypeUrl',
                'url': 'https://$host/c/$id',
              },
            },
          ],
        ],
      });
      final target = TelegramLinkParser.parse(rows.single.single.url!)!;
      expect(target.kind, TelegramLinkTargetKind.channel);
      expect(target.channelId, id);
      final expectedHost = host == 'navo.social' ? 't.me' : host;
      expect(target.normalizedUrl, 'https://$expectedHost/c/$id');
      final result = await resolveChannelLink(
        target.channelId!,
        current: () => true,
        query: (request) async {
          expect(request, {
            '@type': 'createSupergroupChat',
            'supergroup_id': id,
            'force': false,
          });
          return chat;
        },
      );
      expect(result, chat);
    });
  }

  test('uncached channel is resolved even if post one is missing', () async {
    final calls = <String>[];
    final result = await resolveChannelLink(
      id,
      current: () => true,
      query: (request) async {
        calls.add(request['@type'] as String);
        switch (request['@type']) {
          case 'createSupergroupChat':
            throw unknown;
          case 'getMessageLinkInfo':
            expect(request['url'], 'https://t.me/c/$id/1');
            return {'chat_id': chatId, 'message': null};
          case 'getChat':
            expect(request['chat_id'], chatId);
            return chat;
          default:
            fail('Unexpected action');
        }
      },
    );
    expect(result, chat);
    expect(calls, ['createSupergroupChat', 'getMessageLinkInfo', 'getChat']);
  });

  test(
    'denial and rate limits do not trigger retries or automatic joins',
    () async {
      for (final message in ['CHANNEL_PRIVATE', 'Too Many Requests']) {
        final error = TdError({
          'code': message == 'CHANNEL_PRIVATE' ? 400 : 429,
          'message': message,
        });
        var calls = 0;
        await expectLater(
          resolveChannelLink(
            id,
            current: () => true,
            query: (_) async {
              calls++;
              throw error;
            },
          ),
          throwsA(same(error)),
        );
        expect(calls, 1);
      }
    },
  );

  test('stale requests and mismatched channels are discarded', () async {
    var active = true;
    expect(
      await resolveChannelLink(
        id,
        current: () => active,
        query: (_) async {
          active = false;
          return chat;
        },
      ),
      isNull,
    );
    expect(
      await resolveChannelLink(
        id,
        current: () => true,
        query: (_) async => {'id': -1000000000123},
      ),
      isNull,
    );
  });

  test(
    'short IDs use the TDLib offset and post, boost and invite paths stay separate',
    () {
      expect(channelChatId(12345), -1000000012345);
      expect(TelegramLinkParser.parse('t.me/c/12345/')?.channelId, 12345);
      for (final path in [
        'c/$id/22',
        'c/$id/5/22',
        'c/$id?boost',
        'c/0',
        'c/-1',
        'c/123abc',
        'c/999999999999',
        'c//123',
        '+abcd',
        'NewsBot',
      ]) {
        expect(
          TelegramLinkParser.parse('https://t.me/$path')?.channelId,
          isNull,
          reason: path,
        );
      }
      expect(TelegramLinkParser.parse('https://t.me.invalid/c/$id'), isNull);
    },
  );
}
