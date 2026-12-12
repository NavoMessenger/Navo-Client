import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_gateway.dart';
import 'package:navo/broadcast/broadcast_models.dart';

class FixtureGateway extends TdBroadcastGateway {
  Map<String, dynamic> chat = {
    'id': 10,
    'title': 'Peer',
    'type': {'@type': 'chatTypePrivate', 'user_id': 100},
  };
  Map<String, dynamic> user = {
    'id': 100,
    'first_name': 'Alice',
    'type': {'@type': 'userTypeRegular'},
  };
  Map<String, dynamic> group = {
    'is_channel': false,
    'is_forum': false,
    'status': {'@type': 'chatMemberStatusMember'},
  };
  Map<String, dynamic> topic = {
    'info': {'forum_topic_id': 8, 'is_closed': false},
  };
  BroadcastError? queryError;
  String canSend = 'canSendMessageToUserResultOk';
  final requests = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> query(int slot, Map<String, dynamic> r) async {
    if (queryError != null) throw queryError!;
    requests.add(r);
    return switch (r['@type']) {
      'getChat' => chat,
      'getMe' => {'id': 42},
      'getUser' => user,
      'canSendMessageToUser' => {'@type': canSend},
      'getBasicGroup' || 'getSupergroup' => group,
      'getForumTopic' => topic,
      'getChats' => {
        'chat_ids': [10],
      },
      'loadChats' => {'@type': 'ok'},
      _ => throw StateError('Unexpected request: $r'),
    };
  }

  void supergroup({bool channel = false, bool forum = false}) {
    chat = {
      'id': 10,
      'title': 'Group',
      'type': {
        '@type': 'chatTypeSupergroup',
        'supergroup_id': 100,
        'is_channel': channel,
      },
      'permissions': {'can_send_basic_messages': true, 'can_send_photos': true},
    };
    group = {
      'is_channel': channel,
      'is_forum': forum,
      'status': {'@type': 'chatMemberStatusMember'},
    };
  }
}

void main() {
  late FixtureGateway gateway;
  final target = BroadcastTarget(chatId: 10, title: 'Peer');
  setUp(() => gateway = FixtureGateway());
  test('private recipients receive first name from fresh user data', () async {
    final result = await gateway.check(1, BroadcastKind.private, target, false);
    expect(result.valid, true);
    expect(result.target.name, 'Alice');
    expect(
      gateway.requests.any(
        (r) => r['@type'] == 'canSendMessageToUser' && r['only_local'] == false,
      ),
      true,
    );
  });
  test('self, bots, deleted users and secret chats are rejected', () async {
    gateway.chat['type'] = {'@type': 'chatTypePrivate', 'user_id': 42};
    expect(
      (await gateway.check(1, BroadcastKind.private, target, false)).reason,
      'excludedUser',
    );
    gateway.chat['type'] = {'@type': 'chatTypePrivate', 'user_id': 100};
    for (final type in ['userTypeBot', 'userTypeDeleted', 'userTypeUnknown']) {
      gateway.user['type'] = {'@type': type};
      expect(
        (await gateway.check(1, BroadcastKind.private, target, false)).reason,
        'excludedUser',
      );
    }
    gateway.chat['type'] = {'@type': 'chatTypeSecret', 'user_id': 100};
    expect(
      (await gateway.check(1, BroadcastKind.private, target, false)).reason,
      'wrongKind',
    );
  });
  test(
    'paid private recipients and restricted new chats cannot pass preflight',
    () async {
      gateway.canSend = 'canSendMessageToUserResultUserHasPaidMessages';
      expect(
        (await gateway.check(1, BroadcastKind.private, target, false)).reason,
        'paid',
      );
      gateway.canSend = 'canSendMessageToUserResultUserRestrictsNewChats';
      expect(
        (await gateway.check(1, BroadcastKind.private, target, false)).reason,
        'cannotSend',
      );
    },
  );
  test('group content permissions distinguish text and images', () async {
    gateway.supergroup();
    gateway.chat['permissions'] = {
      'can_send_basic_messages': true,
      'can_send_photos': false,
    };
    expect(
      (await gateway.check(1, BroadcastKind.group, target, false)).valid,
      true,
    );
    expect(
      (await gateway.check(1, BroadcastKind.group, target, true)).reason,
      'cannotSend',
    );
  });
  test(
    'restricted member permissions override general group permission',
    () async {
      gateway.supergroup();
      gateway.group['status'] = {
        '@type': 'chatMemberStatusRestricted',
        'is_member': true,
        'permissions': {
          'can_send_basic_messages': false,
          'can_send_photos': false,
        },
      };
      expect(
        (await gateway.check(1, BroadcastKind.group, target, false)).reason,
        'cannotSend',
      );
    },
  );
  test(
    'left, banned and nonmember restricted users cannot send to groups',
    () async {
      gateway.supergroup();
      for (final type in [
        'chatMemberStatusLeft',
        'chatMemberStatusBanned',
        'chatMemberStatusRestricted',
      ]) {
        gateway.group['status'] = {'@type': type, 'is_member': false};
        expect(
          (await gateway.check(1, BroadcastKind.group, target, false)).reason,
          'cannotSend',
        );
      }
    },
  );
  test(
    'channel publishing requires creator or posting administrator',
    () async {
      gateway.supergroup(channel: true);
      expect(
        (await gateway.check(1, BroadcastKind.channel, target, false)).reason,
        'cannotSend',
      );
      gateway.group['status'] = {
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'can_post_messages': true},
      };
      expect(
        (await gateway.check(1, BroadcastKind.channel, target, false)).valid,
        true,
      );
      gateway.group['status'] = {
        '@type': 'chatMemberStatusCreator',
        'is_member': true,
      };
      expect(
        (await gateway.check(1, BroadcastKind.channel, target, true)).valid,
        true,
      );
    },
  );
  test(
    'forum groups require explicit topic and recheck closed topic permissions',
    () async {
      gateway.supergroup(forum: true);
      expect(
        (await gateway.check(1, BroadcastKind.group, target, false)).reason,
        'selectTopic',
      );
      final topic = BroadcastTarget(chatId: 10, title: 'Group', topicId: 8);
      expect(
        (await gateway.check(1, BroadcastKind.group, topic, false)).valid,
        true,
      );
      gateway.topic['info'] = {'forum_topic_id': 8, 'is_closed': true};
      expect(
        (await gateway.check(1, BroadcastKind.group, topic, false)).reason,
        'topicClosed',
      );
    },
  );
  test('paid groups are skipped before message submission', () async {
    gateway.supergroup();
    gateway.group['paid_message_star_count'] = 5;
    expect(
      (await gateway.check(1, BroadcastKind.group, target, false)).reason,
      'paid',
    );
  });
  test('task kind cannot silently change destination class', () async {
    gateway.supergroup(channel: true);
    expect(
      (await gateway.check(1, BroadcastKind.group, target, false)).reason,
      'wrongKind',
    );
    gateway.supergroup();
    expect(
      (await gateway.check(1, BroadcastKind.channel, target, false)).reason,
      'wrongKind',
    );
  });
  test(
    'folder and archive filtering use Telegram lists without editing folders',
    () async {
      await gateway.chats(1, BroadcastKind.private, folderId: 7);
      expect(gateway.requests.first['chat_list'], {
        '@type': 'chatListFolder',
        'chat_folder_id': 7,
      });
      expect(
        gateway.requests.any((r) => '${r['@type']}'.contains('edit')),
        false,
      );
      gateway.requests.clear();
      await gateway.chats(
        1,
        BroadcastKind.private,
        folderId: -1,
        loadMore: true,
      );
      expect(gateway.requests.first['chat_list'], {'@type': 'chatListArchive'});
    },
  );
  test('picker filters bots as well as preflight', () async {
    gateway.user['type'] = {'@type': 'userTypeBot'};
    expect(await gateway.chats(1, BroadcastKind.private), isEmpty);
  });
  test(
    'an unavailable destination is excluded without hiding account restrictions',
    () async {
      gateway.queryError = BroadcastError('CHANNEL_PRIVATE', code: 403);
      expect(
        (await gateway.check(1, BroadcastKind.private, target, false)).reason,
        'cannotSend',
      );
      gateway.queryError = BroadcastError('FLOOD_WAIT_30', code: 429);
      await expectLater(
        gateway.check(1, BroadcastKind.private, target, false),
        throwsA(isA<BroadcastError>()),
      );
      gateway.queryError = BroadcastError('AUTH_KEY_UNREGISTERED', code: 401);
      await expectLater(
        gateway.check(1, BroadcastKind.private, target, false),
        throwsA(isA<BroadcastError>()),
      );
    },
  );
}
