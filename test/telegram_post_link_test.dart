import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_message_navigation_scope.dart';
import 'package:navo/chat/telegram_link_parser.dart';
import 'package:navo/chat/telegram_post_link.dart';
import 'package:navo/chat/telegram_url.dart';

void main() {
  test('channel-only bot buttons accept aliases and tracking, not actions', () {
    for (final raw in [
      'telegram.dog/c/4436638001?single',
      'https://telegram.me/s/c/4436638001',
      'https://navo.social/c/4436638001?utm_source=bot',
      'tg:privatepost?channel=4436638001',
      'tg://privatepost?channel=4436638001',
    ]) {
      expect(TelegramLinkParser.parse(raw)?.channelId, 4436638001, reason: raw);
    }
    for (final raw in [
      't.me/c/4436638001?boost',
      't.me/c/4436638001?thread=13',
      'tg://privatepost?channel=4436638001&post=',
      'tg://privatepost?channel=4436638001&channel=1',
    ]) {
      expect(TelegramLinkParser.parse(raw)?.channelId, isNull, reason: raw);
    }
  });

  test(
    'only navigate genuine peer domains and preserve the original editor URL',
    () {
      const raw = 'https://news.t.me/57?start=a%2Bb';
      expect(
        TelegramLinkParser.parse(raw)?.normalizedUrl,
        'https://t.me/news/57?start=a%2Bb',
      );
      expect(TelegramUrl.normalize(raw), raw);
      expect(TelegramLinkParser.parse('t.me/s/News')?.username, 'News');
      for (final raw in [
        'https://other.example/?url=https://t.me/news',
        'https://web.t.me/',
        'https://foo.bar.t.me/',
        'https://news.t.me.example/',
        'https://navo.social/s/proxy?server=example.org',
      ]) {
        expect(TelegramLinkParser.isTelegramLink(raw), isFalse, reason: raw);
      }
    },
  );

  test('topic number and post number remain distinct across URLs', () {
    for (final raw in [
      't.me/News/13/57',
      'news.t.me/13/57',
      'navo.social/s/News/13/57',
      'tg:resolve?domain=News&post=57&thread=13',
      't.me/c/4436638001/13/57',
      't.me/s/c/4436638001/57?thread=13',
      'tg://privatepost?channel=4436638001&post=57&thread=13',
    ]) {
      final result = TelegramPostLink.parse(raw);
      expect(result?.topic, 13, reason: raw);
      expect(result?.post, 57, reason: raw);
      if (raw.contains('4436638001')) {
        expect(result?.channelId, 4436638001);
      } else {
        expect(result?.username?.toLowerCase(), 'news');
      }
    }
    for (final raw in [
      't.me/c/123',
      't.me/News/0',
      't.me/News/13/2147483648',
      't.me/c/123/13/no',
      't.me/News/13/57/2',
    ]) {
      expect(TelegramPostLink.parse(raw), isNull, reason: raw);
    }
  });

  test(
    'use TDLib message and topic IDs without shifting or inventing a post',
    () {
      final address = TelegramPostLink.parse('t.me/News/13/57');
      const topic = {
        'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 13},
      };
      expect(
        telegramPostDestination(topic, TelegramPostLink.parse('t.me/News/13')),
        (threadId: 13, messageId: null, fallbackPost: null),
      );
      expect(telegramPostDestination(topic, address), (
        threadId: 13,
        messageId: null,
        fallbackPost: 57,
      ));
      expect(
        telegramPostDestination({
          'message': {
            'id': 58 << 20,
            'topic_id': {
              '@type': 'messageTopicThread',
              'message_thread_id': 12 << 20,
            },
          },
        }, address),
        (threadId: 12 << 20, messageId: 58 << 20, fallbackPost: null),
      );
    },
  );

  test('only scroll in place if the live chat and topic both match', () {
    int? thread;
    final scope = ChatMessageNavigationScope(
      chatId: 7,
      currentThreadId: () => thread,
      scrollToMessage: (_) async {},
      child: const SizedBox(),
    );
    expect(scope.matches(7, null), isTrue);
    thread = 13;
    expect(scope.matches(7, null), isFalse);
    expect(scope.matches(7, 14), isFalse);
    expect(scope.matches(8, 13), isFalse);
    expect(scope.matches(7, 13), isTrue);
  });
}
