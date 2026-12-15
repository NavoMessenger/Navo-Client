import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/member_batch.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  const owner = {'@type': 'chatMemberStatusCreator'};
  const admin = {
    '@type': 'chatMemberStatusAdministrator',
    'rights': {'can_restrict_members': true},
  };
  const member = {'@type': 'chatMemberStatusMember'};
  test('only owners or authorized admins can moderate', () {
    expect(canManageMembers(owner), isTrue);
    expect(canManageMembers(admin), isTrue);
    expect(
      canManageMembers({'@type': 'chatMemberStatusAdministrator'}),
      isFalse,
    );
    expect(canManageMembers(member), isFalse);
    expect(ordinaryMember(null), isFalse);
    expect(
      ordinaryMember({
        '@type': 'chatMemberStatusRestricted',
        'is_member': false,
      }),
      isFalse,
    );
  });
  for (final ban in [true, false]) {
    test(
      'checks targets, protects managers and self, stops on rate limit ban=$ban',
      () async {
        final writes = <int>[];
        final results = <int, bool>{};
        final batch = MemberBatch(-10, (q) async {
          if (q['@type'] == 'getMe') return {'id': 1};
          expect(q['chat_id'], -10);
          final id = q['member_id']['user_id'] as int;
          if (q['@type'] == 'getChatMember') {
            return {
              'member_id': q['member_id'],
              'status': switch (id) {
                1 => admin,
                2 => owner,
                3 => admin,
                _ => member,
              },
            };
          }
          writes.add(id);
          if (ban) {
            expect(q['@type'], 'banChatMember');
            expect(q['revoke_messages'], false);
            expect(q['banned_until_date'], 0);
          } else {
            expect(q['@type'], 'setChatMemberStatus');
            expect(q['status']['@type'], 'chatMemberStatusLeft');
          }
          if (id == 5) throw TdError({'code': 429});
          return {'@type': 'ok'};
        }, () => true);
        await batch.run(
          actor: 1,
          ids: [1, 2, 3, 4, 4, 5, 6],
          ban: ban,
          completed: (id, ok) => results[id] = ok,
        );
        expect(writes, [4, 5]);
        expect(results, {1: false, 2: false, 3: false, 4: true, 5: false});
      },
    );
  }
  test(
    'stops before write when account changes or cancelled during target lookup',
    () async {
      var current = true;
      final requests = <String>[];
      final batch = MemberBatch(-1, (q) async {
        requests.add(q['@type']);
        if (q['@type'] == 'getMe') return {'id': 1};
        if (q['member_id']['user_id'] == 2) current = false;
        return {
          'member_id': q['member_id'],
          'status': current ? owner : member,
        };
      }, () => current);
      await batch.run(
        actor: 1,
        ids: [2, 3],
        ban: true,
        completed: (_, ok) => expect(ok, false),
      );
      expect(requests, ['getMe', 'getChatMember', 'getChatMember']);
    },
  );
}
