import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/me_profile_cache.dart';
import 'package:navo/tdlib/peer_details.dart';
import 'package:navo/tdlib/td_models.dart';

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

    test(
      'active aliases keep server order without repeats or disabled handles',
      () {
        expect(
          PeerDetailsParser.allActiveUsernames({
            'usernames': {
              'active_usernames': [' First ', 'second', 'FIRST', ' ', 9],
              'editable_username': 'other',
              'disabled_usernames': ['hidden'],
            },
          }),
          ['First', 'second'],
        );
        expect(
          PeerDetailsParser.allActiveUsernames({
            'usernames': {
              'active_usernames': [],
              'editable_username': 'Hidden',
              'disabled_usernames': ['hidden'],
            },
          }),
          isEmpty,
        );
      },
    );

    test('renaming the editable name preserves primary and other aliases', () {
      final names = PeerUsernames.fromPeer({
        'usernames': {
          'active_usernames': ['Primary', 'EditMe', 'Last'],
          'editable_username': 'EditMe',
        },
      });
      expect(names.primary, 'Primary');
      expect(names.editable, 'EditMe');
      expect(names.afterEdit('Next').label, '@Primary  @Next  @Last');
      expect(names.afterEdit('').active, ['Primary', 'Last']);
      final contact = Contact(
        id: 1,
        name: 'User',
        usernames: names.active,
        statusText: '',
      );
      expect(contact.matchesUsername('LAST'), isTrue);
      expect(contact.matchesUsername('absent'), isFalse);
      expect(contact.usernameLabel, names.label);
    });

    test(
      'cached profile keeps aliases and reads legacy primary-only entries',
      () {
        const seed = MeProfileSeed(
          userId: 5,
          name: 'Name',
          usernames: ['Primary', 'Other'],
        );
        expect(
          MeProfileSeed.fromJson(seed.toJson())!.usernames,
          seed.usernames,
        );
        expect(
          MeProfileSeed.fromJson({
            'name': 'Name',
            'username': 'Old',
          })!.usernames,
          ['Old'],
        );
      },
    );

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
