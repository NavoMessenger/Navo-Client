import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/bot_share_consent.dart';
import 'package:navo/chat/chat_send_permissions.dart';

void main() {
  const member = {'@type': 'chatMemberStatusMember'};
  const left = {'@type': 'chatMemberStatusLeft'};
  const owner = {'@type': 'chatMemberStatusCreator', 'is_member': true};
  const admin = {
    '@type': 'chatMemberStatusAdministrator',
    'can_be_edited': true,
    'rights': {'can_manage_chat': true, 'can_delete_messages': true},
  };
  const join = {'bot_is_member': true};
  const grant = {
    'bot_administrator_rights': {'can_delete_messages': true},
  };
  test('membership never promotes and existing members need no change', () {
    expect(botGrant(join, owner, left, {}).invite, isTrue);
    expect(botGrant(join, owner, left, {}).added, isEmpty);
    expect(botGrant(join, member, member, {}).invite, isFalse);
    expect(() => botGrant(join, member, left, {}), throwsStateError);
    expect(
      botGrant(join, member, left, {'can_invite_users': true}).invite,
      isTrue,
    );
  });
  test(
    'grant is a precise difference and fails closed on missing authority',
    () {
      expect(botGrant(grant, owner, admin, {}).added, isEmpty);
      expect(
        botGrant(grant, owner, member, {}).added,
        contains('can_delete_messages'),
      );
      expect(() => botGrant(grant, admin, member, {}), throwsStateError);
      expect(() => botGrant(grant, owner, {}, {}), throwsStateError);
      expect(
        () => botGrant(
          {
            'bot_administrator_rights': {'unknown': true},
          },
          owner,
          member,
          {},
        ),
        throwsStateError,
      );
    },
  );
  test(
    'revalidation prevents stale approvals, cancellation and duplicate sends',
    () async {
      var checks = 0, sends = 0;
      Future<bool> run(bool ok, bool stale) => confirmBotShare(
        check: () async {
          checks++;
          return stale ? 'rights $checks' : 'unchanged';
        },
        confirm: (_) async => ok,
        submit: () async {
          sends++;
        },
      );
      expect(await run(false, false), false);
      expect(checks, 1);
      await expectLater(run(true, true), throwsStateError);
      expect(sends, 0);
      expect(await run(true, false), true);
      expect(sends, 1);
    },
  );
  test(
    'partial permissions or slow mode offer boosts without replacing input',
    () {
      const access = GroupBoostAccess(required: 2, applied: 1);
      expect(
        access.offersUnlock(const ChatSendPermissions.all(), slowMode: false),
        false,
      );
      expect(
        access.offersUnlock(const ChatSendPermissions.all(), slowMode: true),
        true,
      );
      expect(
        access.offersUnlock(
          ChatSendPermissions.fromTd({'can_send_photos': false}),
          slowMode: false,
        ),
        true,
      );
      expect(
        const GroupBoostAccess(
          applied: 2,
          required: 2,
        ).offersUnlock(const ChatSendPermissions.none(), slowMode: true),
        false,
      );
    },
  );
}
