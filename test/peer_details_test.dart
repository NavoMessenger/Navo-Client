import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/peer_details.dart';

void main() {
  group('PeerDetailsParser', () {
    test('distinguishes all TDLib chat peer kinds', () {
      expect(
        PeerDetailsParser.chatKind({
          'type': {'@type': 'chatTypePrivate', 'user_id': 1},
        }),
        ChatPeerKind.privateChat,
      );
      expect(
        PeerDetailsParser.chatKind({
          'type': {'@type': 'chatTypeSecret', 'user_id': 1},
        }),
        ChatPeerKind.secret,
      );
      expect(
        PeerDetailsParser.chatKind({
          'type': {'@type': 'chatTypeBasicGroup', 'basic_group_id': 2},
        }),
        ChatPeerKind.basicGroup,
      );
      expect(
        PeerDetailsParser.chatKind({
          'type': {
            '@type': 'chatTypeSupergroup',
            'supergroup_id': 3,
            'is_channel': false,
          },
        }),
        ChatPeerKind.supergroup,
      );
      expect(
        PeerDetailsParser.chatKind({
          'type': {
            '@type': 'chatTypeSupergroup',
            'supergroup_id': 4,
            'is_channel': true,
          },
        }),
        ChatPeerKind.channel,
      );
    });

    test('uses active username before editable and legacy values', () {
      expect(
        PeerDetailsParser.primaryUsername({
          'usernames': {
            'active_usernames': ['public_name', 'secondary'],
            'editable_username': 'editable_name',
          },
          'username': 'legacy_name',
        }),
        'public_name',
      );
      expect(
        PeerDetailsParser.primaryUsername({
          'usernames': {
            'active_usernames': <String>[],
            'editable_username': 'editable_name',
          },
        }),
        'editable_name',
      );
    });

    test('keeps bot and self as user dimensions, not chat kinds', () {
      expect(
        PeerDetailsParser.userKind({
          'id': 7,
          'type': {'@type': 'userTypeBot'},
        }),
        PeerUserKind.bot,
      );
      expect(
        PeerDetailsParser.userKind({
          'id': 8,
          'type': {'@type': 'userTypeRegular'},
        }, meId: 8),
        PeerUserKind.selfUser,
      );
    });

    test('derives administrator capabilities from explicit rights', () {
      final details = PeerDetailsParser.membership({
        '@type': 'chatMemberStatusAdministrator',
        'rights': {
          '@type': 'chatAdministratorRights',
          'can_manage_chat': true,
          'can_delete_messages': true,
          'can_restrict_members': false,
          'can_invite_users': true,
        },
      });

      expect(details.state, MembershipState.administrator);
      expect(details.isMember, isTrue);
      expect(details.capabilities.canManageGroup, isTrue);
      expect(details.capabilities.canManageAutoDelete, isTrue);
      expect(details.capabilities.canRestrictMembers, isFalse);
      expect(details.capabilities.canInviteUsers, isTrue);
    });

    test('does not turn an unknown membership response into left', () {
      final details = PeerDetailsParser.membership(null);
      expect(details.state, MembershipState.unknown);
      expect(details.isMember, isFalse);
      expect(details.capabilities.canLeave, isFalse);
    });
  });
}
