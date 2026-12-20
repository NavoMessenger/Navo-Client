import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_invite.dart';
import 'package:navo/resource/resource_catalog.dart';
import 'package:navo/summary/summary_result.dart';

void main() {
  test('public invite uses one Navo URL for display, copy and share', () {
    final link = ChatInvite.public('Example_Group');
    expect(link.isPublic, isTrue);
    expect(link.display, 'navo.social/Example_Group');
    expect(link.url, 'https://${ChatInvite.publicPrefix}Example_Group');
    expect(link.url, 'https://navo.social/Example_Group');
  });

  test('private and additional invites preserve every byte', () {
    for (final url in [
      'https://t.me/+aB_c-D',
      'https://telegram.me/joinchat/AaBb?x=%2B',
      'https://t.me/foo?start=abc%2B',
    ]) {
      final link = ChatInvite.original(url);
      expect(link.isPublic, isFalse);
      expect(link.url, url);
      expect(link.display, url);
      expect(ChatInvite.originalUrl({'invite_link': url}), url);
      expect(
        ChatInvite.originalUrl({
          'invite_link': {'invite_link': url},
        }),
        url,
      );
    }
  });

  test('resource cards never turn internal IDs into public usernames', () {
    const raw = 'https://t.me/+aB_c-D?x=%2B';
    ResourceEntry entry(String name) => ResourceEntry.fromJson({
      'username': name,
      'invite_link': raw,
      'kind': 'channel',
    });
    expect(entry('entry-123').shareLink!.url, raw);
    expect(entry('').shareLink!.display, raw);
    expect(entry('@Example').shareLink!.display, 'navo.social/Example');
    expect(entry('Example').shareLink!.url, 'https://navo.social/Example');
  });

  test('summary copy preserves content and adds no footer', () {
    const result = SummaryResult(
      title: '摘要',
      bullets: ['@Alice t.me/Group/1', 'navo.social/example'],
      todo: '确认时间',
      raw: '',
    );
    const body =
        '摘要\n群聊 · 今天\n\n1. @Alice t.me/Group/1\n2. navo.social/example\n\n→ 确认时间';
    expect(result.formatShareText(chatTitle: '群聊', rangeLabel: '今天'), body);
    const footer = '—— 由 Navo AI · navo.social/navoapp';
    expect(
      result.formatShareText(chatTitle: '群聊', rangeLabel: '今天', footer: footer),
      '$body\n\n$footer',
    );
  });
}
