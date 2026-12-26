import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/community_passport/community_passport_views.dart';

class _Sender extends BadgeAccount {
  _Sender()
    : super(AccountSummary(slot: 15, userId: 456, name: 'Sender', phone: ''));
  bool active = true;
  int target = 765;
  String allowed = 'canSendMessageToUserResultOk';
  bool contact = true;
  final messages = <Map<String, dynamic>>[];
  @override
  bool get valid => active;
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> q) async {
    switch (q['@type']) {
      case 'getMe':
        return {'id': 456};
      case 'getUser':
        return {
          'id': 765,
          'type': {'@type': 'userTypeRegular'},
          'is_contact': contact,
        };
      case 'canSendMessageToUser':
        return {'@type': allowed};
      case 'createPrivateChat':
        return {
          '@type': 'chat',
          'id': 831,
          'type': {'@type': 'chatTypePrivate', 'user_id': target},
        };
      case 'sendMessage':
        messages.add(q);
        return {'@type': 'message', 'id': 22, 'chat_id': 831};
      default:
        throw StateError('unexpected query');
    }
  }
}

void main() {
  const id = '12345678-abcd-4234-8abc-123456789012';
  test(
    'invitation never identifies a recipient or badge in the public URL',
    () {
      expect(
        () => badgeInviteLink('not-valid'),
        throwsA(isA<CommunityPassportException>()),
      );
      if (badgeTestnetOrigin == null) {
        expect(
          () => badgeInviteLink(id),
          throwsA(isA<CommunityPassportException>()),
        );
        return;
      }
      expect(
        badgeInviteLink(id).toString(),
        'https://ton-testnet.navo.im/invite#$id',
      );
    },
  );
  test(
    'only a pending invitation to this contact can enter the Telegram queue',
    () async {
      final account = _Sender();
      bool pending = true;
      bool change = false;
      Future<void> send() => sendBadgeInviteMessage(
        account,
        765,
        id,
        isCurrent: () => account.active,
        stillPending: () async {
          if (change) account.active = false;
          return pending;
        },
      );
      final failed = throwsA(isA<CommunityPassportException>());
      account.contact = false;
      await expectLater(send(), failed);
      account.contact = true;
      account.allowed = 'canSendMessageToUserResultUserHasPaidMessages';
      await expectLater(send(), failed);
      account.allowed = 'canSendMessageToUserResultOk';
      account.target = 222;
      await expectLater(send(), failed);
      account.target = 765;
      pending = false;
      await expectLater(send(), failed);
      pending = true;
      change = true;
      await expectLater(send(), failed);
      expect(account.messages, isEmpty);
      account.active = true;
      change = false;
      await send();
      final out = account.messages.single;
      expect(out['chat_id'], 831);
      expect(out['options'], isNull);
      final content = out['input_message_content'];
      expect(content['clear_draft'], isFalse);
      expect(content['text']['text'], badgeInviteMessage(id));
      expect(content['link_preview_options']['is_disabled'], isFalse);
    },
    skip: badgeTestnetOrigin == null,
  );
}
