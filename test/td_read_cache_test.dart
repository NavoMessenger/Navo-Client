import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/snapshot_retention.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_read_cache.dart';
import 'package:navo/tdlib/user_read_refresh.dart';

const userRequest = {'@type': 'getUser', 'user_id': 7};
void main() {
  test(
    'volatile file and message reads only share matching in-flight work',
    () async {
      final cache = TdReadCache();
      for (final method in [
        'getFile',
        'getMessage',
        'getMessageLocally',
        'getMessageProperties',
      ]) {
        final request = <String, dynamic>{
          '@type': method,
          if (method == 'getFile')
            'file_id': 77
          else ...{
            'chat_id': 3,
            'message_id': 77,
          },
        };
        final gate = Completer<Map<String, dynamic>>();
        var calls = 0;
        Future<Map<String, dynamic>> fetch() {
          calls++;
          return gate.future;
        }

        const short = Duration(seconds: 2);
        final first = cache.read(10, request, fetch, requestTimeout: short);
        expect(
          cache.read(10, request, fetch, requestTimeout: short),
          same(first),
        );
        final separateAccount = cache.read(
          20,
          request,
          fetch,
          requestTimeout: short,
        );
        final separateTimeout = cache.read(
          10,
          request,
          fetch,
          requestTimeout: const Duration(seconds: 12),
        );
        final explicitRefresh = cache.read(
          10,
          request,
          fetch,
          requestTimeout: short,
          refresh: true,
        );
        expect(calls, 4);
        gate.complete({'id': 77});
        await Future.wait([
          first,
          separateAccount,
          separateTimeout,
          explicitRefresh,
        ]);
        await cache.read(10, request, fetch, requestTimeout: short);
        expect(calls, 5);
        expect(cache.cached(10, request), isNull);
      }
    },
  );
  test(
    'same missing entity single flight; reopening known entities sends no request',
    () async {
      final cache = TdReadCache();
      final result = Completer<Map<String, dynamic>>();
      var calls = 0;
      Future<Map<String, dynamic>> fetch() {
        calls++;
        return result.future;
      }

      final a = cache.read(10, userRequest, fetch),
          b = cache.read(10, userRequest, fetch);
      expect(identical(a, b), isTrue);
      result.complete({'id': 7, 'first_name': 'Alice'});
      await Future.wait([a, b]);
      await cache.read(10, userRequest, fetch);
      expect(calls, 1);
    },
  );
  test(
    'early update hydrates complete data with no bootstrap request; known zero is valid',
    () async {
      final cache = TdReadCache();
      var calls = 0;
      cache.ingest(10, {
        '@type': 'updateUser',
        'user': {'id': 7, 'first_name': 'Alice'},
      });
      cache.ingest(10, {
        '@type': 'updateOption',
        'name': 'x',
        'value': {'@type': 'optionValueInteger', 'value': 0},
      });
      Future<Map<String, dynamic>> fetch() async {
        calls++;
        return {};
      }

      expect((await cache.read(10, userRequest, fetch))['first_name'], 'Alice');
      expect(
        (await cache.read(10, {
          '@type': 'getOption',
          'name': 'x',
        }, fetch))['value'],
        0,
      );
      expect(calls, 0);
    },
  );
  test(
    'partial status is not a full user; late snapshot cannot replace status',
    () async {
      final cache = TdReadCache();
      final result = Completer<Map<String, dynamic>>();
      final pending = cache.read(10, userRequest, () => result.future);
      cache.ingest(10, {
        '@type': 'updateUserStatus',
        'user_id': 7,
        'status': {'@type': 'userStatusOnline'},
      });
      expect(cache.cached(10, userRequest), isNull);
      result.complete({
        'id': 7,
        'first_name': 'Alice',
        'status': {'@type': 'userStatusOffline'},
      });
      final user = await pending;
      expect(user['first_name'], 'Alice');
      expect(user['status'], {'@type': 'userStatusOnline'});
    },
  );
  test(
    'my_id aliases getMe/getUser and a late self query respects updateUser',
    () async {
      final cache = TdReadCache();
      final result = Completer<Map<String, dynamic>>();
      final pending = cache.read(10, {'@type': 'getMe'}, () => result.future);
      cache.ingest(10, {
        '@type': 'updateUser',
        'user': {'id': 7, 'first_name': 'New'},
      });
      result.complete({'id': 7, 'first_name': 'Old'});
      expect((await pending)['first_name'], 'New');
      var calls = 0;
      final me = await cache.read(10, {'@type': 'getMe'}, () async {
        calls++;
        return {};
      });
      expect(me['first_name'], 'New');
      expect(calls, 0);
      final other = TdReadCache();
      other.ingest(10, {
        '@type': 'updateOption',
        'name': 'my_id',
        'value': {'value': '7'},
      });
      other.ingest(10, {
        '@type': 'updateUser',
        'user': {'id': 7, 'first_name': 'Self'},
      });
      expect(
        (await other.read(10, {'@type': 'getMe'}, () async {
          calls++;
          return {};
        }))['first_name'],
        'Self',
      );
      expect(calls, 0);
    },
  );
  test(
    'a synchronous update while dispatching a read retains its field',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChat', 'chat_id': 50};
      cache.ingest(10, {
        '@type': 'updateNewChat',
        'chat': {'id': 50, 'title': 'Cached', 'unread_count': 0},
      });
      expect(cache.debugSnapshot['mergeEntries'], 0);

      final result = await cache.read(10, request, () async {
        cache.ingest(10, {
          '@type': 'updateChatTitle',
          'chat_id': 50,
          'title': 'Live',
        });
        return {'id': 50, 'title': 'Old', 'unread_count': 2};
      }, refresh: true);

      expect(result['title'], 'Live');
      expect(result['unread_count'], 2);
      expect(cache.debugSnapshot['mergeEntries'], 0);
    },
  );

  test(
    'cold getMe cleanup preserves metadata for overlapping user reads',
    () async {
      final cache = TdReadCache();
      final meReply = Completer<Map<String, dynamic>>();
      final userReply = Completer<Map<String, dynamic>>();
      final me = cache.read(10, {'@type': 'getMe'}, () => meReply.future);
      final user = cache.read(10, userRequest, () => userReply.future);
      for (final id in [7, 8]) {
        cache.ingest(10, {
          '@type': 'updateUser',
          'user': {'id': id, 'first_name': 'Live $id'},
        });
      }
      expect(cache.debugSnapshot['mergeEntries'], 2);
      meReply.complete({'id': 8, 'first_name': 'Old'});
      expect((await me)['first_name'], 'Live 8');
      expect(cache.debugSnapshot['mergeEntries'], 1);
      userReply.complete({'id': 7, 'first_name': 'Old'});
      expect((await user)['first_name'], 'Live 7');
      expect(cache.debugSnapshot['mergeEntries'], 0);
    },
  );

  test('failed bootstrap does not retry until explicit refresh', () async {
    final cache = TdReadCache();
    var calls = 0;
    Future<Map<String, dynamic>> fetch() async {
      calls++;
      throw StateError('offline');
    }

    await expectLater(cache.read(10, userRequest, fetch), throwsStateError);
    await expectLater(cache.read(10, userRequest, fetch), throwsStateError);
    expect(calls, 1);
    await expectLater(
      cache.read(10, userRequest, fetch, refresh: true),
      throwsStateError,
    );
    expect(calls, 2);
  });
  test(
    'closed client rejects late response and cannot populate another account',
    () async {
      final cache = TdReadCache();
      final result = Completer<Map<String, dynamic>>();
      final pending = cache.read(10, userRequest, () => result.future);
      final error = expectLater(pending, throwsStateError);
      cache.clearClient(10);
      cache.ingest(20, {
        '@type': 'updateUser',
        'user': {'id': 7, 'first_name': 'Other'},
      });
      result.complete({'id': 7, 'first_name': 'Old'});
      await error;
      expect(cache.cached(10, userRequest), isNull);
      expect(cache.cached(20, userRequest)?['first_name'], 'Other');
    },
  );
  test(
    'ended calls cannot be revived by chat or group-call snapshots',
    () async {
      final cache = TdReadCache();
      cache.ingest(10, {
        '@type': 'updateGroupCall',
        'group_call': {'id': 88, 'is_active': false, 'scheduled_start_date': 0},
      });
      final chat = await cache.read(
        10,
        {'@type': 'getChat', 'chat_id': 50},
        () async => {
          'id': 50,
          'video_chat': {'group_call_id': 88},
        },
      );
      expect((chat['video_chat'] as Map)['group_call_id'], 0);
      cache.ingest(10, {
        '@type': 'updateChatVideoChat',
        'chat_id': 50,
        'video_chat': {'group_call_id': 88},
      });
      expect(
        (cache.cached(10, {'@type': 'getChat', 'chat_id': 50})!['video_chat']
            as Map)['group_call_id'],
        0,
      );
      cache.ingest(10, {
        '@type': 'updateGroupCall',
        'group_call': {'id': 88, 'is_active': true},
      });
      expect(cache.isCallEnded(10, 88), isTrue);
      expect(cache.isCallEnded(20, 88), isFalse);
      cache.ingest(10, {
        '@type': 'updateChatVideoChat',
        'chat_id': 50,
        'video_chat': {'group_call_id': 89},
      });
      expect(
        (cache.cached(10, {'@type': 'getChat', 'chat_id': 50})!['video_chat']
            as Map)['group_call_id'],
        89,
      );
    },
  );
  test('scheduled calls are retained even after their scheduled timestamp', () {
    final cache = TdReadCache();
    cache.ingest(10, {
      '@type': 'updateGroupCall',
      'group_call': {'id': 88, 'is_active': false, 'scheduled_start_date': 1},
    });
    expect(cache.isCallEnded(10, 88), isFalse);
  });
  test(
    'chat partial updates merge into a complete snapshot without losing other fields',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChat', 'chat_id': 50};
      cache.ingest(10, {
        '@type': 'updateNewChat',
        'chat': {'id': 50, 'title': 'Old', 'unread_count': 3},
      });
      cache.ingest(10, {
        '@type': 'updateChatTitle',
        'chat_id': 50,
        'title': 'New',
      });
      final chat = await cache.read(
        10,
        request,
        () async => throw StateError('unexpected request'),
      );
      expect(chat['title'], 'New');
      expect(chat['unread_count'], 3);
    },
  );
  test('command invalidates only data not confirmed by an update', () async {
    final cache = TdReadCache();
    const request = {'@type': 'getChat', 'chat_id': 50};
    const command = {'@type': 'setChatTitle', 'chat_id': 50};
    cache.ingest(10, {
      '@type': 'updateNewChat',
      'chat': {'id': 50, 'title': 'Old'},
    });
    await cache.runCommand(10, command, () async => {});
    expect(cache.cached(10, request), isNull);
    cache.ingest(10, {
      '@type': 'updateNewChat',
      'chat': {'id': 50, 'title': 'Old'},
    });
    await cache.runCommand(10, command, () async {
      cache.ingest(10, {
        '@type': 'updateChatTitle',
        'chat_id': 50,
        'title': 'New',
      });
      return {};
    });
    expect(cache.cached(10, request)?['title'], 'New');
    expect(cache.debugSnapshot['commandEntries'], 0);
  });
  test(
    'overlapping commands retain only their account’s live versions',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChat', 'chat_id': 50};
      const command = {'@type': 'setChatTitle', 'chat_id': 50};
      for (final client in [10, 20]) {
        cache.ingest(client, {
          '@type': 'updateNewChat',
          'chat': {'id': 50, 'title': 'Old $client'},
        });
      }
      expect(cache.debugSnapshot['commandEntries'], 0);
      final first = Completer<Map<String, dynamic>>();
      final second = Completer<Map<String, dynamic>>();
      final commandOne = cache.runCommand(10, command, () => first.future);
      final commandTwo = cache.runCommand(10, command, () => second.future);
      for (final client in [10, 20]) {
        cache.ingest(client, {
          '@type': 'updateChatTitle',
          'chat_id': 50,
          'title': 'Live $client',
        });
      }
      expect(cache.debugSnapshot['commandEntries'], 1);
      final error = expectLater(commandOne, throwsStateError);
      first.completeError(StateError('send failed'));
      await error;
      expect(cache.debugSnapshot['commandEntries'], 1);
      second.complete({});
      await commandTwo;
      expect(cache.cached(10, request)?['title'], 'Live 10');
      expect(cache.cached(20, request)?['title'], 'Live 20');
      expect(cache.debugSnapshot['commandEntries'], 0);
    },
  );

  test(
    'late command completion after client clear leaves new data intact',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChat', 'chat_id': 50};
      final reply = Completer<Map<String, dynamic>>();
      final command = cache.runCommand(10, {
        '@type': 'setChatTitle',
        'chat_id': 50,
      }, () => reply.future);
      cache.clearClient(10);
      cache.ingest(10, {
        '@type': 'updateNewChat',
        'chat': {'id': 50, 'title': 'Fresh'},
      });
      reply.complete({});
      await command;
      expect(cache.cached(10, request)?['title'], 'Fresh');
    },
  );

  test('explicit account query keeps live updates for that account', () async {
    const read = {'@type': 'getChat', 'chat_id': 50};
    final response = Completer<Map<String, dynamic>>();
    final client = TdClient.forTesting(
      clients: {0: 10, 1: 20},
      query: (request, id) {
        expect(request['@type'], 'setChatTitle');
        expect(id, 20);
        return response.future;
      },
    );
    for (final id in [10, 20]) {
      client.applyUpdateForTesting({
        '@client_id': id,
        '@type': 'updateNewChat',
        'chat': {'id': 50, 'title': 'Old $id'},
      });
    }
    final pending = client.queryTo({
      '@type': 'setChatTitle',
      'chat_id': 50,
    }, 20);
    client.applyUpdateForTesting({
      '@client_id': 20,
      '@type': 'updateChatTitle',
      'chat_id': 50,
      'title': 'Updated',
    });
    expect(client.readCacheSnapshot['commandEntries'], 1);
    response.complete({'@type': 'ok'});
    await pending;
    expect(client.cachedRead(read, clientId: 10)?['title'], 'Old 10');
    expect(client.cachedRead(read, clientId: 20)?['title'], 'Updated');
    expect(client.readCacheSnapshot['commandEntries'], 0);
  });

  test(
    'command invalidation rejects a late read after a new one starts',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChat', 'chat_id': 50};
      final response = Completer<Map<String, dynamic>>();
      final oldRead = cache.read(10, request, () => response.future);
      final rejected = expectLater(oldRead, throwsStateError);
      await cache.runCommand(10, {
        '@type': 'setChatTitle',
        'chat_id': 50,
      }, () async => {});
      final newRead = cache.read(10, request, () async => {'title': 'New'});
      response.complete({'title': 'Old'});
      await rejected;
      expect((await newRead)['title'], 'New');
      expect(cache.cached(10, request)?['title'], 'New');
    },
  );

  test('background limit survives live updates and a pending merge', () async {
    final cache = TdReadCache();
    final pending = Completer<Map<String, dynamic>>();
    final read = cache.read(10, userRequest, () => pending.future);
    final largePhoto = {'payload': 'x' * (4 << 20)};
    cache.ingest(10, {
      '@type': 'updateUser',
      'user': {'id': 7, 'profile_photo': largePhoto, 'first_name': 'New'},
    });
    cache.setRetentionMode(SnapshotRetentionMode.background);
    expect(cache.cached(10, userRequest)?['first_name'], 'New');

    pending.complete({'id': 7, 'first_name': 'Old'});
    expect((await read)['first_name'], 'New');
    expect(cache.cached(10, userRequest), isNull);

    void ingestUsers() {
      for (var id = 100; id < 1300; id++) {
        cache.ingest(10, {
          '@type': 'updateUser',
          'user': {'id': id, 'first_name': 'Synthetic'},
        });
      }
    }

    ingestUsers();
    expect(cache.debugSnapshot['entries'], SnapshotRetention.backgroundEntries);
    cache.setRetentionMode(SnapshotRetentionMode.foreground);
    expect(cache.debugSnapshot['entries'], SnapshotRetention.backgroundEntries);
    ingestUsers();
    expect(cache.debugSnapshot['entries'], 1200);
  });

  test(
    'folder metadata is not confused with rules and deletion evicts details',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChatFolder', 'chat_folder_id': 1};
      await cache.read(
        10,
        request,
        () async => {'name': 'Old', 'include_groups': true},
      );
      cache.ingest(10, {
        '@type': 'updateChatFolders',
        'chat_folders': [
          {'id': 1, 'name': 'New'},
        ],
      });
      expect(cache.cached(10, request), isNull);
      final folder = await cache.read(
        10,
        request,
        () async => {'name': 'New', 'include_groups': false},
      );
      expect(folder['include_groups'], isFalse);
      cache.ingest(10, {'@type': 'updateChatFolders', 'chat_folders': []});
      expect(cache.cached(10, request), isNull);
    },
  );
  test(
    'query-only history is never cached and security reads remain fresh',
    () async {
      final cache = TdReadCache();
      var calls = 0;
      Future<Map<String, dynamic>> fetch() async {
        calls++;
        return {};
      }

      for (final method in [
        'getChatHistory',
        'getPasswordState',
        'getAuthorizationState',
        'getStarTransactions',
      ]) {
        await cache.read(10, {'@type': method}, fetch);
        await cache.read(10, {'@type': method}, fetch);
      }
      expect(calls, 8);
    },
  );
  test(
    'client receives updates before views and reconnect does not trigger requests',
    () async {
      var calls = 0;
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async {
          calls++;
          return {};
        },
      );
      client.applyUpdateForTesting({
        '@client_id': 10,
        '@type': 'updateUser',
        'user': {'id': 7, 'first_name': 'Alice'},
      });
      client.applyUpdateForTesting({
        '@client_id': 10,
        '@type': 'updateOption',
        'name': 'my_id',
        'value': {'value': '7'},
      });
      await client.query({'@type': 'getMe'});
      await client.query(userRequest);
      client.applyUpdateForTesting({
        '@client_id': 10,
        '@type': 'updateConnectionState',
        'state': {'@type': 'connectionStateReady'},
      });
      client.applyUpdateForTesting({
        '@client_id': 10,
        '@type': 'updateAuthorizationState',
        'authorization_state': {'@type': 'authorizationStateReady'},
      });
      client.applyUpdateForTesting({
        '@client_id': 10,
        '@type': 'updateChatFolders',
        'chat_folders': [],
      });
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
    },
  );
  test(
    'explicit UI retry bypasses a failed read without enabling auto retries',
    () async {
      var calls = 0;
      var fail = true;
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async {
          calls++;
          if (fail) throw StateError('offline');
          return {'id': 7, 'first_name': 'Alice'};
        },
      );
      await expectLater(td.query(userRequest), throwsStateError);
      await expectLater(td.query(userRequest), throwsStateError);
      expect(calls, 1);
      fail = false;
      await runUserReadRefresh(() => td.query(userRequest));
      expect(calls, 2);
      await td.query(userRequest);
      expect(calls, 2);
    },
  );
  test(
    'notification/privacy zero and empty updates are complete snapshots',
    () async {
      final cache = TdReadCache();
      var calls = 0;
      Future<Map<String, dynamic>> fetch() async {
        calls++;
        return {};
      }

      cache.ingest(10, {
        '@type': 'updateScopeNotificationSettings',
        'scope': {'@type': 'notificationSettingsScopePrivateChats'},
        'notification_settings': {'mute_for': 0},
      });
      cache.ingest(10, {
        '@type': 'updateUserPrivacySettingRules',
        'setting': {'@type': 'userPrivacySettingShowPhoneNumber'},
        'rules': {'rules': <Map<String, dynamic>>[]},
      });
      expect(
        (await cache.read(10, {
          '@type': 'getScopeNotificationSettings',
          'scope': {'@type': 'notificationSettingsScopePrivateChats'},
        }, fetch))['mute_for'],
        0,
      );
      expect(
        (await cache.read(10, {
          '@type': 'getUserPrivacySettingRules',
          'setting': {'@type': 'userPrivacySettingShowPhoneNumber'},
        }, fetch))['rules'],
        isEmpty,
      );
      expect(calls, 0);
    },
  );
  test(
    'active account queries reject late results, explicit background reads stay scoped',
    () async {
      final result = Completer<Map<String, dynamic>>();
      final td = TdClient.forTesting(
        clients: {0: 10, 1: 20},
        query: (_, _) => result.future,
      );
      final active = td.query(userRequest),
          explicit = td.queryTo(userRequest, 10);
      final rejected = expectLater(active, throwsStateError);
      td.activateForTesting(1);
      result.complete({'id': 7, 'first_name': 'Old account'});
      await rejected;
      expect((await explicit)['first_name'], 'Old account');
      expect(td.cachedRead(userRequest), isNull);
    },
  );
}
