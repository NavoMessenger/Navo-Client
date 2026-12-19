import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_invite.dart';
import 'package:navo/summary/summary_result.dart';

void main() {
  test('public invite uses Telegram except for explicit sharing', () {
    final link = ChatInvite.public('Example_Group');
    expect(link.original, 'https://t.me/Example_Group');
    expect(link.share, 'https://navo.social/Example_Group');
    expect(link.original, 'https://t.me/Example_Group');
  });

  test('private and additional invites preserve every byte', () {
    for (final url in [
      'https://t.me/+aB_c-D',
      'https://telegram.me/joinchat/AaBb?x=%2B',
      'https://t.me/foo?start=abc%2B',
    ]) {
      final link = ChatInvite.original(url);
      expect(link.original, url);
      expect(link.share, url);
    }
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
