import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/call/group/group_call_manager.dart';
import 'package:navo/call/group/group_call_media_engine.dart';
import 'package:navo/call/group/group_call_store.dart';
import 'package:navo/tdlib/td_client.dart' show TdError;
import 'package:permission_handler/permission_handler.dart';

Map<String, dynamic> sender(int id, {bool chat = false}) => {
  '@type': chat ? 'messageSenderChat' : 'messageSenderUser',
  chat ? 'chat_id' : 'user_id': id,
};
Map<String, dynamic> participant(
  int id,
  String order, {
  bool chat = false,
  bool self = false,
  bool screen = false,
}) => {
  'participant_id': sender(id, chat: chat),
  'order': order,
  'is_current_user': self,
  screen ? 'screen_sharing_video_info' : 'video_info': {
    'endpoint_id': 'endpoint$id',
    'source_groups': [],
    'is_paused': false,
  },
};

class FakeEngine implements GroupCallMediaEngine {
  final stream = StreamController<Map<String, dynamic>>.broadcast();
  final calls = <String>[];
  final arguments = <Map<String, dynamic>>[];
  Completer<void>? createBarrier, stopBarrier;
  bool supported = true, permissionGranted = true;
  final failingCommands = <String>{};
  final barriers = <String, Completer<void>>{};
  final results = <String, dynamic>{};
  Completer<dynamic>? presentationBarrier;
  @override
  Stream<Map<String, dynamic>> get events => stream.stream;
  @override
  Future<bool> available() async => supported;
  @override
  Future<Map<String, dynamic>> create(int session) async {
    calls.add('create');
    await createBarrier?.future;
    return {'audio_source_id': -12, 'payload': '{}'};
  }

  @override
  Future<void> connect(String payload) async {
    calls.add('connect');
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    if (failingCommands.contains('stop')) throw StateError('stop failed');
    await stopBarrier?.future;
  }

  @override
  Future<dynamic> command(
    String method, [
    Map<String, dynamic> args = const {},
  ]) async {
    calls.add(method);
    arguments.add(args);
    if (failingCommands.contains(method))
      throw PlatformException(code: 'fixture', message: method);
    await barriers[method]?.future;
    if (results.containsKey(method)) return results[method];
    if (method == 'requestPermission') return permissionGranted;
    if (method == 'initPresentation')
      return presentationBarrier == null
          ? {'audio_source_id': -21, 'payload': '{}'}
          : await presentationBarrier!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'macOS capture permissions use the group bridge and preserve denial',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final calls = <MethodCall>[];
      bool granted = true;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(NativeGroupCallMediaEngine.methods, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'create')
          return {'payload': '{}', 'audio_source_id': 1};
        return granted;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(
          NativeGroupCallMediaEngine.methods,
          null,
        );
      });
      final engine = NativeGroupCallMediaEngine();
      await engine.create(42);
      expect(
        await requestGroupCallPermission(engine, Permission.microphone),
        true,
      );
      expect(calls.last.method, 'requestPermission');
      expect(calls.last.arguments, {'kind': 'microphone', 'session': 42});
      granted = false;
      expect(
        await requestGroupCallPermission(engine, Permission.camera),
        false,
      );
      expect(calls.last.arguments, {'kind': 'camera', 'session': 42});
    },
  );
  test('native group commands include their captured generation', () async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(NativeGroupCallMediaEngine.methods, (
      call,
    ) async {
      calls.add(call);
      return call.method == 'create'
          ? {'payload': '{}', 'audio_source_id': 1}
          : null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        NativeGroupCallMediaEngine.methods,
        null,
      ),
    );
    final engine = NativeGroupCallMediaEngine();
    await engine.stop();
    expect(calls, isEmpty);
    await engine.create(12);
    await engine.command('setMuted', {'muted': true});
    expect((calls.last.arguments as Map)['session'], 12);
    await engine.create(13);
    await engine.stop();
    expect((calls.last.arguments as Map)['session'], 13);
  });
  test(
    'last group listener cancels the native channel and can resubscribe',
    () async {
      const channel = MethodChannel('navo/group_call_media/events');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final first = NativeGroupCallMediaEngine().events.listen((_) {});
      final second = NativeGroupCallMediaEngine().events.listen((_) {});
      await first.cancel();
      expect(calls, ['listen']);
      await second.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['listen', 'cancel']);
      await NativeGroupCallMediaEngine().events.listen((_) {}).cancel();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['listen', 'cancel', 'listen', 'cancel']);
    },
  );
  group('media ownership barrier', () {
    test('rejects a second owner until async teardown completes', () async {
      final c = CallSessionCoordinator(),
          a = Object(),
          b = Object(),
          done = Completer<void>();
      expect(c.claim(a, () => done.future), true);
      final ending = c.stopCurrent();
      expect(c.claim(b, () async {}), false);
      expect(c.claim(a, () async {}), false);
      done.complete();
      await ending;
      expect(c.claim(b, () async {}), true);
    });
    test('failed teardown retains ownership and permits retry', () async {
      final c = CallSessionCoordinator(), a = Object();
      var attempts = 0;
      c.claim(a, () async {
        if (attempts++ == 0) throw StateError('busy');
      });
      await expectLater(c.stopCurrent(), throwsStateError);
      expect(c.owns(a), true);
      await c.stopCurrent();
      expect(c.occupied, false);
    });
    test('foreign release cannot free a live handle', () {
      final c = CallSessionCoordinator(), a = Object();
      c.claim(a, () async {});
      c.release(Object());
      expect(c.owns(a), true);
    });
  });
  group('participants', () {
    test('user and channel with same numeric id stay distinct', () {
      final store = GroupCallStore();
      store.updateParticipant(participant(1, 'a'));
      store.updateParticipant(participant(1, 'b', chat: true));
      expect(store.participants.length, 2);
    });
    test('sorts by descending TDLib order and empty order removes', () {
      final store = GroupCallStore();
      store.updateParticipant(participant(1, 'a'));
      store.updateParticipant(participant(2, 'b'));
      expect(store.participants.first['participant_id'], sender(2));
      store.updateParticipant(participant(2, ''));
      expect(store.participants.length, 1);
    });
    test('subscription budget prioritizes pin and screen, skips self', () {
      final store = GroupCallStore();
      for (var i = 1; i < 8; i++) {
        store.updateParticipant(
          participant(i, '$i', self: i == 1, screen: i == 2),
        );
      }
      final videos = store.videos(pinned: 'endpoint3', limit: 4);
      expect(videos.length, 4);
      expect(videos[0]['endpoint_id'], 'endpoint3');
      expect(videos[1]['endpoint_id'], 'endpoint2');
      expect(videos.any((v) => v['endpoint_id'] == 'endpoint1'), false);
    });
    test('paused video is unsubscribed', () {
      final store = GroupCallStore();
      final p = participant(1, 'a');
      (p['video_info'] as Map)['is_paused'] = true;
      store.updateParticipant(p);
      expect(store.videos(), isEmpty);
    });
    test('page shifts ordinary videos while retaining pinned presentation', () {
      final store = GroupCallStore();
      for (var i = 1; i <= 10; i++) {
        store.updateParticipant(participant(i, '$i', screen: i == 1));
      }
      final a = store.videos(limit: 4), b = store.videos(offset: 4, limit: 4);
      expect(a.first['endpoint_id'], 'endpoint1');
      expect(b.first['endpoint_id'], 'endpoint1');
      expect(
        a
            .skip(1)
            .map((v) => v['endpoint_id'])
            .toSet()
            .intersection(b.skip(1).map((v) => v['endpoint_id']).toSet()),
        isEmpty,
      );
    });
  });
  group('scoped joining and teardown', () {
    late FakeEngine engine;
    late GroupCallManager manager;
    late List<(Map<String, dynamic>, int)> requests;
    Completer<Map<String, dynamic>>? joinBarrier,
        segmentBarrier,
        muteBarrier,
        shareBarrier;
    bool privateInvite = false;
    final failingQueries = <String>{};
    setUp(() {
      privateInvite = false;
      failingQueries.clear();
      shareBarrier = null;
      segmentBarrier = null;
      muteBarrier = null;
      engine = FakeEngine();
      requests = [];
      manager = GroupCallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        query: (req, client) async {
          requests.add((req, client));
          if (failingQueries.contains(req['@type']))
            throw TdError({'code': 400, 'message': 'FIXTURE'});
          if (req['@type'] == 'toggleGroupCallParticipantIsMuted' &&
              muteBarrier != null)
            return await muteBarrier!.future;
          if (req['@type'] == 'startGroupCallScreenSharing') {
            return shareBarrier == null
                ? {'text': '{}'}
                : await shareBarrier!.future;
          }
          if (req['@type'] == 'getGroupCall')
            return {
              'id': 5,
              'is_active': true,
              'is_video_chat': true,
              'scheduled_start_date': 0,
              'title': 'test',
            };
          if (req['@type'] == 'getVideoChatInviteLink') {
            if (privateInvite)
              throw TdError({'code': 400, 'message': 'CHAT_PUBLIC_REQUIRED'});
            return {'url': 'https://t.me/example?videochat=fixture'};
          }
          if (req['@type'] == 'getChat')
            return {
              'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 99},
            };
          if (req['@type'] == 'getSupergroupFullInfo')
            return {
              'invite_link': {'invite_link': 'https://t.me/+fixture'},
            };
          if (req['@type'] == 'getGroupCallStreamSegment')
            return await segmentBarrier!.future;
          if (req['@type'] == 'joinVideoChat') {
            return joinBarrier == null
                ? {'text': '{}'}
                : await joinBarrier!.future;
          }
          return {};
        },
      );
    });
    tearDown(() async {
      joinBarrier = null;
      await manager.leave();
      manager.dispose();
      await engine.stream.close();
    });
    void authorizePublishing() {
      manager.store.call['can_enable_video'] = true;
      manager.store.updateParticipant(
        participant(7, 'a', self: true)..['can_unmute_self'] = true,
      );
    }

    Future<void> join() => manager.join(
      accountSlot: 3,
      accountClientId: 19,
      targetChatId: 55,
      callId: 5,
      identity: sender(7),
    );
    test(
      'all requests use captured client and initial join disables capture',
      () async {
        await join();
        expect(requests.every((r) => r.$2 == 19), true);
        final params =
            requests
                    .firstWhere((r) => r.$1['@type'] == 'joinVideoChat')
                    .$1['join_parameters']
                as Map;
        expect(params['is_muted'], true);
        expect(params['is_my_video_enabled'], false);
        expect(params['audio_source_id'], -12);
        expect(manager.phase, GroupCallPhase.joining);
        manager.handleMediaEvent({
          'session': manager.generation,
          'type': 'state',
          'state': 'connected',
        });
        expect(manager.phase, GroupCallPhase.connected);
      },
    );
    test(
      'another call cannot replace a live group handle without teardown',
      () async {
        await join();
        await expectLater(
          manager.join(
            accountSlot: 3,
            accountClientId: 19,
            targetChatId: 66,
            callId: 6,
          ),
          throwsStateError,
        );
        expect(manager.groupCallId, 5);
        expect(engine.calls.where((s) => s == 'create').length, 1);
      },
    );
    test('duplicate join runs once', () async {
      engine.createBarrier = Completer<void>();
      final a = join(), b = join();
      expect(identical(a, b), true);
      engine.createBarrier!.complete();
      await Future.wait([a, b]);
      expect(engine.calls.where((s) => s == 'create').length, 1);
    });
    test(
      'leaving during native creation drains then stops without joining',
      () async {
        engine.createBarrier = Completer<void>();
        final entering = join();
        await Future<void>.delayed(Duration.zero);
        final leaving = manager.leave();
        engine.createBarrier!.complete();
        await entering;
        await leaving;
        expect(requests.any((r) => r.$1['@type'] == 'joinVideoChat'), false);
        expect(engine.calls.last, 'stop');
        expect(manager.coordinator.occupied, false);
      },
    );
    test(
      'leaving while remote join pending never connects stale handle',
      () async {
        joinBarrier = Completer();
        final entering = join();
        await Future<void>.delayed(Duration.zero);
        final leaving = manager.leave();
        joinBarrier!.complete({'text': '{}'});
        await entering;
        await leaving;
        expect(engine.calls.contains('connect'), false);
        expect(requests.any((r) => r.$1['@type'] == 'leaveGroupCall'), true);
      },
    );
    test(
      'old native callbacks and foreign group updates are discarded',
      () async {
        await join();
        manager.handleMediaEvent({
          'session': 0,
          'type': 'state',
          'state': 'connected',
        });
        expect(manager.phase, GroupCallPhase.joining);
        manager.handleUpdate({
          '@type': 'updateGroupCallParticipant',
          'group_call_id': 999,
          'participant': participant(2, 'a'),
        });
        expect(manager.store.participants, isEmpty);
      },
    );
    test(
      'failed availability releases media ownership without creating',
      () async {
        engine.supported = false;
        await expectLater(join(), throwsStateError);
        expect(manager.phase, GroupCallPhase.failed);
        expect(manager.coordinator.occupied, false);
        expect(engine.calls.contains('create'), false);
      },
    );
    test('server mute forces native mute while preserving identity', () async {
      await join();
      manager.muted = false;
      final p = participant(7, 'a', self: true)
        ..['is_muted_for_all_users'] = true;
      manager.handleUpdate({
        '@type': 'updateGroupCallParticipant',
        'group_call_id': 5,
        'participant': p,
      });
      await Future<void>.delayed(Duration.zero);
      expect(manager.muted, true);
      expect(engine.calls.last, 'setMuted');
    });
    test('listener cannot publish despite spare call video capacity', () async {
      await join();
      manager.store.call['can_enable_video'] = true;
      manager.store.updateParticipant(
        participant(7, 'a', self: true)
          ..['can_unmute_self'] = false
          ..['is_muted_for_all_users'] = true,
      );
      final before = engine.calls.length;
      await expectLater(manager.setVideo(true), throwsStateError);
      await expectLater(manager.setSharing('d:1'), throwsStateError);
      await expectLater(manager.setMuted(false), throwsStateError);
      expect(engine.calls.length, before);
      expect(
        requests.any((r) => r.$1['@type'] == 'startGroupCallScreenSharing'),
        false,
      );
    });
    test(
      'already speaking participant can publish without unmute flag',
      () async {
        await join();
        manager.store.call['can_enable_video'] = true;
        manager.store.updateParticipant(
          participant(7, 'a', self: true)
            ..['can_unmute_self'] = false
            ..['is_muted_for_all_users'] = false,
        );
        expect(manager.store.canSpeak, true);
        expect(manager.store.canBroadcastVideo, true);
      },
    );
    test(
      'revoking speaker permission stops capture even when server video cleanup fails',
      () async {
        await join();
        authorizePublishing();
        manager.videoEnabled = true;
        failingQueries.add('toggleGroupCallIsMyVideoEnabled');
        manager.handleUpdate({
          '@type': 'updateGroupCallParticipant',
          'group_call_id': 5,
          'participant': participant(7, 'a', self: true)
            ..['can_unmute_self'] = false
            ..['is_muted_for_all_users'] = true,
        });
        await Future<void>.delayed(Duration.zero);
        expect(manager.videoEnabled, false);
        expect(engine.calls.where((c) => c == 'setVideoEnabled').length, 2);
        // Last native command is the rollback, which must remain disabled.
        expect(engine.arguments.last['enabled'], false);
      },
    );
    test(
      'hand toggles immediately after success and follows server updates',
      () async {
        await join();
        manager.store.updateParticipant(participant(7, 'a', self: true));
        await manager.toggleHandRaised();
        expect(manager.handRaised, true);
        await manager.toggleHandRaised();
        expect(manager.handRaised, false);
        final actions = requests
            .where(
              (r) => r.$1['@type'] == 'toggleGroupCallParticipantIsHandRaised',
            )
            .toList();
        expect(actions.map((r) => r.$1['is_hand_raised']), [true, false]);
        expect(
          actions.every(
            (r) =>
                r.$2 == 19 &&
                r.$1['participant_id'].toString() == sender(7).toString(),
          ),
          true,
        );
        manager.handleUpdate({
          '@type': 'updateGroupCallParticipant',
          'group_call_id': 5,
          'participant': participant(7, 'a', self: true)
            ..['is_hand_raised'] = true,
        });
        expect(manager.handRaised, true);
      },
    );
    test(
      'late local screen texture cannot return after sharing stops',
      () async {
        await join();
        manager.sharing = true;
        final frame = {
          'session': manager.generation,
          'type': 'videoSize',
          'endpoint': 'local_screen',
          'textureId': 123,
          'width': 1280,
          'height': 720,
        };
        manager.handleMediaEvent(frame);
        expect(manager.textures['local_screen'], isNotNull);
        await manager.setSharing(null);
        manager.handleMediaEvent(frame);
        expect(manager.textures.containsKey('local_screen'), false);
      },
    );
    test(
      'macOS microphone and camera controls reach media after authorization',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await join();
        manager.store.updateParticipant(
          participant(7, 'a', self: true)..['can_unmute_self'] = true,
        );
        manager.store.call['can_enable_video'] = true;
        await manager.setMuted(false);
        await manager.setVideo(true);
        expect(manager.muted, false);
        expect(manager.videoEnabled, true);
        expect(engine.calls.where((m) => m == 'requestPermission').length, 2);
        expect(engine.calls.contains('setVideoEnabled'), true);
        expect(
          requests.map((r) => r.$1['@type']),
          containsAll([
            'toggleGroupCallParticipantIsMuted',
            'toggleGroupCallIsMyVideoEnabled',
          ]),
        );
      },
    );
    test(
      'permission denial leaves capture and server settings untouched',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await join();
        manager.store.updateParticipant(
          participant(7, 'a', self: true)..['can_unmute_self'] = true,
        );
        manager.store.call['can_enable_video'] = true;
        engine.permissionGranted = false;
        final before = requests.length;
        await expectLater(
          manager.setMuted(false),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'reason',
              'microphone_denied',
            ),
          ),
        );
        await expectLater(
          manager.setVideo(true),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'reason',
              'camera_denied',
            ),
          ),
        );
        expect(requests.length, before);
        expect(manager.muted, true);
        expect(manager.videoEnabled, false);
        expect(engine.calls.contains('setVideoEnabled'), false);
      },
    );
    test(
      'presentation connecting and connected never change the main call phase',
      () async {
        await join();
        manager.phase = GroupCallPhase.connected;
        for (final state in ['connecting', 'connected']) {
          manager.handleMediaEvent({
            'session': manager.generation,
            'type': 'presentationState',
            'state': state,
          });
          expect(manager.phase, GroupCallPhase.connected);
        }
        expect(engine.calls.contains('stop'), false);
      },
    );
    for (final state in ['closed', 'failed', 'timeout']) {
      test(
        'presentation $state stops only sharing and preserves microphone/camera',
        () async {
          await join();
          manager.phase = GroupCallPhase.connected;
          manager.muted = false;
          manager.videoEnabled = true;
          authorizePublishing();
          await manager.setSharing('d:1');
          manager.handleMediaEvent({
            'session': manager.generation,
            'type': 'presentationState',
            'state': state,
          });
          await Future<void>.delayed(Duration.zero);
          expect(manager.phase, GroupCallPhase.connected);
          expect(manager.sharing, false);
          expect(manager.muted, false);
          expect(manager.videoEnabled, true);
          expect(engine.calls.contains('stop'), false);
          expect(requests.any((r) => r.$1['@type'] == 'leaveGroupCall'), false);
        },
      );
    }
    test('refusing mobile capture never opens a presentation', () async {
      await join();
      authorizePublishing();
      engine.results['prepareScreenShare'] = false;
      await manager.setSharing('mobile');
      expect(engine.calls.last, 'prepareScreenShare');
      expect(engine.calls, isNot(contains('initPresentation')));
      expect(
        requests.any((r) => r.$1['@type'] == 'startGroupCallScreenSharing'),
        false,
      );
      expect(manager.sharing, false);
    });

    test('mobile revocation during grant cannot publish to Telegram', () async {
      await join();
      authorizePublishing();
      final barrier = engine.barriers['prepareScreenShare'] = Completer<void>();
      engine.results['prepareScreenShare'] = true;
      final start = manager.setSharing('mobile');
      manager.handleMediaEvent({
        'session': manager.generation,
        'type': 'screenShareStopped',
      });
      barrier.complete();
      await expectLater(start, throwsA(isA<GroupCallSharingException>()));
      expect(engine.calls, isNot(contains('initPresentation')));
      expect(
        requests.any((r) => r.$1['@type'] == 'startGroupCallScreenSharing'),
        false,
      );
      expect(manager.sharing, false);
    });

    test(
      'invalid mobile presentation payload is never sent to Telegram',
      () async {
        await join();
        authorizePublishing();
        engine.results['prepareScreenShare'] = true;
        engine.results['initPresentation'] = {
          'audio_source_id': 0,
          'payload': '',
        };
        await expectLater(
          manager.setSharing('mobile'),
          throwsA(isA<GroupCallSharingException>()),
        );
        expect(engine.calls.last, 'stopScreenShare');
        expect(
          requests.any((r) => r.$1['@type'] == 'startGroupCallScreenSharing'),
          isFalse,
        );
        expect(manager.sharing, isFalse);
        expect(manager.active, isTrue);
      },
    );

    test('mobile OS stop leaves camera, mic and main call running', () async {
      await join();
      authorizePublishing();
      manager.phase = GroupCallPhase.connected;
      manager.muted = false;
      manager.videoEnabled = true;
      engine.results['prepareScreenShare'] = true;
      await manager.setSharing('mobile');
      expect(
        engine.calls,
        containsAllInOrder([
          'prepareScreenShare',
          'initPresentation',
          'connectPresentation',
          'startScreenShare',
        ]),
      );
      expect(manager.sharing, true);
      manager.handleMediaEvent({
        'session': manager.generation - 1,
        'type': 'screenShareStopped',
      });
      expect(manager.sharing, true);
      manager.handleMediaEvent({
        'session': manager.generation,
        'type': 'screenShareStopped',
      });
      await Future<void>.delayed(Duration.zero);
      expect(engine.calls.last, 'stopScreenShare');
      expect(requests.last.$1['@type'], 'endGroupCallScreenSharing');
      expect(manager.sharing, false);
      expect(manager.phase, GroupCallPhase.connected);
      expect(manager.muted, false);
      expect(manager.videoEnabled, true);
      expect(engine.calls, isNot(contains('stop')));
    });

    test('cancel during consent stops locally before a late grant', () async {
      await join();
      authorizePublishing();
      final gate = engine.barriers['prepareScreenShare'] = Completer<void>();
      engine.results['prepareScreenShare'] = true;
      final starting = manager.setSharing('mobile');
      final stopping = manager.setSharing(null);
      expect(engine.calls.last, 'stopScreenShare');
      await stopping;
      gate.complete();
      await starting;
      expect(engine.calls, isNot(contains('initPresentation')));
      expect(manager.sharing, false);
      expect(manager.active, true);
    });

    test('cancelling pending server join undoes late success', () async {
      await join();
      authorizePublishing();
      shareBarrier = Completer();
      final starting = manager.setSharing('display');
      await Future<void>.delayed(Duration.zero);
      expect(requests.last.$1['@type'], 'startGroupCallScreenSharing');
      final stopping = manager.setSharing(null);
      expect(engine.calls.last, 'stopScreenShare');
      await stopping;
      shareBarrier!.complete({'text': '{}'});
      await starting;
      expect(engine.calls, isNot(contains('connectPresentation')));
      expect(requests.last.$1['@type'], 'endGroupCallScreenSharing');
      expect(manager.sharing, false);
      expect(manager.active, true);
    });

    for (final step in ['connectPresentation', 'startScreenShare']) {
      test('presentation closed during $step cannot finish sharing', () async {
        await join();
        authorizePublishing();
        final barrier = engine.barriers[step] = Completer<void>();
        final starting = manager.setSharing('display');
        await Future<void>.delayed(Duration.zero);
        expect(engine.calls.last, step);
        manager.handleMediaEvent({
          'session': manager.generation,
          'type': 'presentationState',
          'state': 'closed',
        });
        expect(engine.calls.last, 'stopScreenShare');
        barrier.complete();
        await expectLater(starting, throwsA(isA<GroupCallSharingException>()));
        expect(manager.sharing, false);
        expect(manager.active, true);
        expect(requests.last.$1['@type'], 'endGroupCallScreenSharing');
        if (step == 'connectPresentation')
          expect(engine.calls, isNot(contains('startScreenShare')));
      });
    }

    test('duplicate screen share clicks initialize one presentation', () async {
      await join();
      engine.presentationBarrier = Completer();
      authorizePublishing();
      final a = manager.setSharing('d:1'), b = manager.setSharing('d:1');
      expect(identical(a, b), true);
      engine.presentationBarrier!.complete({
        'audio_source_id': -21,
        'payload': '{}',
      });
      await a;
      expect(manager.sharing, true);
      expect(engine.calls.where((c) => c == 'initPresentation').length, 1);
      expect(
        requests
            .where((r) => r.$1['@type'] == 'startGroupCallScreenSharing')
            .single
            .$1['audio_source_id'],
        -21,
      );
    });
    test(
      'initialization failure is cleaned up and preserves the cause even if cleanup fails',
      () async {
        await join();
        engine.failingCommands.addAll(['initPresentation', 'stopScreenShare']);
        authorizePublishing();
        await expectLater(
          manager.setSharing('d:1'),
          throwsA(
            isA<GroupCallSharingException>()
                .having((e) => e.stage, 'stage', 'initialization')
                .having(
                  (e) => (e.cause as PlatformException).message,
                  'original error',
                  'initPresentation',
                ),
          ),
        );
        expect(engine.calls.last, 'stopScreenShare');
        expect(manager.sharing, false);
        engine.failingCommands.clear();
        authorizePublishing();
        await manager.setSharing('d:1');
        expect(manager.sharing, true);
      },
    );
    for (final stage in ['server', 'connection', 'capture']) {
      test(
        'sharing failure at $stage rolls back without changing microphone or camera',
        () async {
          await join();
          manager.muted = false;
          manager.videoEnabled = true;
          if (stage == 'server')
            failingQueries.add('startGroupCallScreenSharing');
          if (stage == 'connection')
            engine.failingCommands.add('connectPresentation');
          if (stage == 'capture')
            engine.failingCommands.add('startScreenShare');
          authorizePublishing();
          await expectLater(
            manager.setSharing('w:2'),
            throwsA(
              isA<GroupCallSharingException>().having(
                (e) => e.stage,
                'stage',
                stage,
              ),
            ),
          );
          expect(engine.calls.last, 'stopScreenShare');
          expect(requests.last.$1['@type'], 'endGroupCallScreenSharing');
          expect(manager.sharing, false);
          expect(manager.muted, false);
          expect(manager.videoEnabled, true);
          expect(manager.active, true);
        },
      );
    }
    test(
      'leave during presentation init discards completion without publishing',
      () async {
        await join();
        engine.presentationBarrier = Completer();
        authorizePublishing();
        final sharing = manager.setSharing('d:1');
        await manager.leave();
        engine.presentationBarrier!.complete({
          'audio_source_id': -21,
          'payload': '{}',
        });
        await sharing;
        expect(
          requests.any((r) => r.$1['@type'] == 'startGroupCallScreenSharing'),
          false,
        );
        expect(manager.sharing, false);
      },
    );
    test('muted viewer cannot bypass speaking permission', () async {
      await join();
      await expectLater(manager.setMuted(false), throwsStateError);
      expect(
        requests.any(
          (r) => r.$1['@type'] == 'toggleGroupCallParticipantIsMuted',
        ),
        false,
      );
    });
    test(
      'late participant updates cannot repopulate an ended stream',
      () async {
        await join();
        authorizePublishing();
        manager.textures['unified'] = {'textureId': 42};
        manager.inviteHash = 'fixture';
        final leaving = manager.leave();
        void lateParticipant() => manager.handleUpdate({
          '@type': 'updateGroupCallParticipant',
          'group_call_id': 5,
          'participant': participant(9, 'b'),
        });
        lateParticipant();
        await leaving;
        lateParticipant();
        expect(manager.store.participants, isEmpty);
        expect(manager.store.call, isEmpty);
        expect(manager.textures, isEmpty);
        expect(manager.inviteHash, isEmpty);
        expect(manager.participantId, isNull);
      },
    );
    test('stop does not wait for a stalled remote join', () async {
      joinBarrier = Completer();
      final entering = join();
      await Future<void>.delayed(Duration.zero);
      final leaving = manager.leave();
      await Future<void>.delayed(Duration.zero);
      final stopped = engine.calls.contains('stop');
      joinBarrier!.complete({'text': '{}'});
      await Future.wait([entering, leaving]);
      expect(stopped, isTrue);
      expect(engine.calls.where((c) => c == 'stop'), hasLength(1));
    });
    test(
      'failed join clears participants and ignores late video frames',
      () async {
        failingQueries.add('loadGroupCallParticipants');
        await expectLater(join(), throwsA(isA<TdError>()));
        expect(manager.coordinator.occupied, isFalse);
        expect(manager.store.call, isEmpty);
        expect(engine.calls.where((c) => c == 'stop'), hasLength(1));
      },
    );
    test('failed stop keeps ownership and can be retried', () async {
      await join();
      authorizePublishing();
      engine.failingCommands.add('stop');
      await expectLater(manager.leave(), throwsStateError);
      expect(manager.store.participants, isEmpty);
      expect(manager.coordinator.owns(manager), isTrue);
      await expectLater(join(), throwsStateError);
      engine.failingCommands.clear();
      await manager.coordinator.stopCurrent();
      expect(manager.coordinator.occupied, isFalse);
    });
    test(
      'a stale presentation cannot block screen sharing in the next call',
      () async {
        await join();
        authorizePublishing();
        final old = engine.presentationBarrier = Completer();
        final sharing = manager.setSharing('old');
        await manager.leave();
        await join();
        authorizePublishing();
        engine.presentationBarrier = null;
        final next = manager.setSharing('new');
        old.complete({'audio_source_id': -1, 'payload': '{}'});
        await Future.wait([sharing, next]);
        expect(manager.sharing, isTrue);
        expect(
          engine.calls.where((c) => c == 'startScreenShare'),
          hasLength(1),
        );
      },
    );
    test('a participant burst queues one diff per pending batch', () async {
      await join();
      manager.store.updateParticipant(participant(20, 'a'));
      final barrier = engine.barriers['addVideo'] = Completer<void>();
      final first = manager.syncSubscriptions();
      expect(manager.syncSubscriptions(), same(first));
      await Future<void>.delayed(Duration.zero);
      manager.store.updateParticipant(participant(20, ''));
      final next = manager.syncSubscriptions();
      expect(manager.syncSubscriptions(), same(next));
      barrier.complete();
      await Future.wait([first, next]);
      expect(engine.calls.where((c) => c == 'addVideo'), hasLength(1));
      expect(engine.calls.where((c) => c == 'removeVideo'), hasLength(1));
    });
    test('stop barrier blocks new session ownership', () async {
      await join();
      engine.stopBarrier = Completer<void>();
      final leaving = manager.leave();
      await Future<void>.delayed(Duration.zero);
      expect(manager.coordinator.claim(Object(), () async {}), false);
      engine.stopBarrier!.complete();
      await leaving;
      expect(manager.coordinator.occupied, false);
    });
    test('initial connecting remains joining until media connects', () async {
      await join();
      manager.handleMediaEvent({
        'session': manager.generation,
        'type': 'state',
        'state': 'connecting',
      });
      expect(manager.phase, GroupCallPhase.joining);
    });
    test('stream requests deduplicate and deliver decoded bytes', () async {
      await join();
      segmentBarrier = Completer();
      final event = {
        'session': manager.generation,
        'type': 'broadcastPart',
        'segmentId': 1,
        'partId': 2,
        'timestamp': 1000,
        'channelId': 1,
        'quality': 2,
      };
      manager.handleMediaEvent(event);
      manager.handleMediaEvent(event);
      await Future<void>.delayed(Duration.zero);
      expect(
        requests
            .where((r) => r.$1['@type'] == 'getGroupCallStreamSegment')
            .length,
        1,
      );
      segmentBarrier!.complete({
        'data': base64Encode([1, 2, 3]),
      });
      await Future<void>.delayed(Duration.zero);
      final reply = engine.arguments.last;
      expect(reply['status'], 2);
      expect(reply['data'], [1, 2, 3]);
    });
    test(
      'stream overload replies not ready instead of abandoning request',
      () async {
        await join();
        segmentBarrier = Completer();
        for (var i = 0; i < 9; i++) {
          manager.handleMediaEvent({
            'session': manager.generation,
            'type': 'broadcastPart',
            'segmentId': i,
            'partId': 0,
          });
        }
        await Future<void>.delayed(Duration.zero);
        expect(
          requests
              .where((r) => r.$1['@type'] == 'getGroupCallStreamSegment')
              .length,
          8,
        );
        expect(engine.arguments.last['status'], 0);
        expect(engine.arguments.last['segmentId'], 8);
        segmentBarrier!.complete({'data': ''});
        await Future<void>.delayed(Duration.zero);
      },
    );
    test('late stream data cannot reach a released media session', () async {
      await join();
      segmentBarrier = Completer();
      manager.handleMediaEvent({
        'session': manager.generation,
        'type': 'broadcastPart',
        'segmentId': 1,
        'partId': 0,
      });
      await manager.leave();
      segmentBarrier!.complete({
        'data': base64Encode([1]),
      });
      await Future<void>.delayed(Duration.zero);
      expect(engine.calls.contains('broadcastPart'), false);
    });
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      test(
        '$platform lifecycle preserves permission overlays and desktop focus',
        () async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          await join();
          manager.videoEnabled = true;
          manager.store.updateParticipant(participant(8, 'a'));
          final visible = manager.visibleVideos.length;
          engine.calls.clear();
          manager.didChangeAppLifecycleState(AppLifecycleState.inactive);
          await Future<void>.delayed(Duration.zero);
          expect(engine.calls, isEmpty);
          expect(manager.visibleVideos.length, visible);
          manager.didChangeAppLifecycleState(AppLifecycleState.paused);
          manager.didChangeAppLifecycleState(AppLifecycleState.paused);
          await Future<void>.delayed(Duration.zero);
          final mobile =
              platform == TargetPlatform.android ||
              platform == TargetPlatform.iOS;
          expect(
            engine.calls.where((c) => c == 'pauseVideo').length,
            mobile ? 1 : 0,
          );
          expect(manager.visibleVideos.length, mobile ? 0 : visible);
          manager.didChangeAppLifecycleState(AppLifecycleState.resumed);
          await Future<void>.delayed(Duration.zero);
          expect(manager.visibleVideos.length, visible);
        },
      );
    }
    test('camera controls from two windows run in request order', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await join();
      authorizePublishing();
      final barrier = engine.barriers['setVideoEnabled'] = Completer<void>();
      final enable = manager.setVideo(true);
      final disable = manager.setVideo(false);
      await Future<void>.delayed(Duration.zero);
      expect(engine.calls.where((c) => c == 'setVideoEnabled').length, 1);
      expect(manager.controlsBusy, true);
      engine.barriers.remove('setVideoEnabled');
      barrier.complete();
      await Future.wait([enable, disable]);
      expect(manager.videoEnabled, false);
      expect(manager.controlsBusy, false);
      expect(
        requests
            .where((r) => r.$1['@type'] == 'toggleGroupCallIsMyVideoEnabled')
            .map((r) => r.$1['is_my_video_enabled']),
        [true, false],
      );
    });
    test(
      'failed disable does not enable an originally disabled camera',
      () async {
        await join();
        authorizePublishing();
        failingQueries.add('toggleGroupCallIsMyVideoEnabled');
        await expectLater(manager.setVideo(false), throwsA(isA<TdError>()));
        expect(engine.arguments.last['enabled'], false);
        expect(manager.videoEnabled, false);
      },
    );
    test('Windows group sharing uses its native screen preview', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await join();
      engine.results['getScreenSourcePreview'] = Uint8List.fromList([1, 2, 3]);
      expect(await manager.screenSourcePreview('native-source', 5000), [
        1,
        2,
        3,
      ]);
      expect(engine.arguments.last, {
        'sourceId': 'native-source',
        'width': 1120,
      });
    });
    test('queued device commands cannot cross a call generation', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await join();
      authorizePublishing();
      final barrier = engine.barriers['selectCamera'] = Completer<void>();
      final first = manager.selectCamera('first');
      final stale = manager.selectCamera('stale');
      await Future<void>.delayed(Duration.zero);
      await manager.leave();
      await join();
      authorizePublishing();
      engine.barriers.remove('selectCamera');
      barrier.complete();
      await Future.wait([first, stale]);
      expect(engine.calls.where((c) => c == 'selectCamera').length, 1);
    });
    test(
      'speaker rights revoked during server unmute do not open the microphone',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await join();
        authorizePublishing();
        muteBarrier = Completer<Map<String, dynamic>>();
        final unmuting = manager.setMuted(false);
        await Future<void>.delayed(Duration.zero);
        manager.store.updateParticipant(
          participant(7, 'a', self: true)
            ..['can_unmute_self'] = false
            ..['is_muted_for_all_users'] = true,
        );
        muteBarrier!.complete({});
        await expectLater(unmuting, throwsA(isA<StateError>()));
        expect(manager.muted, true);
        expect(engine.arguments.any((args) => args['muted'] == false), false);
      },
    );
    test(
      'speaker rights revoked during camera start roll capture back off',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await join();
        authorizePublishing();
        final barrier = engine.barriers['setVideoEnabled'] = Completer<void>();
        final enabling = manager.setVideo(true);
        await Future<void>.delayed(Duration.zero);
        manager.store.updateParticipant(
          participant(7, 'a', self: true)
            ..['can_unmute_self'] = false
            ..['is_muted_for_all_users'] = true,
        );
        engine.barriers.remove('setVideoEnabled');
        barrier.complete();
        await expectLater(enabling, throwsA(isA<StateError>()));
        expect(manager.videoEnabled, false);
        expect(engine.arguments.last['enabled'], false);
      },
    );
    test('paging with a pinned stream never skips ordinary videos', () async {
      await join();
      for (var i = 1; i <= 20; i++)
        manager.store.updateParticipant(participant(i, '$i', screen: i == 1));
      final seen = <String>{};
      do {
        seen.addAll(
          manager.visibleVideos.map((v) => v['endpoint_id'] as String),
        );
        if (!manager.hasMoreVideos) break;
        manager.videoPage++;
      } while (manager.videoPage < 30);
      expect(seen.length, 20);
      expect(manager.hasMoreVideos, false);
    });
    test(
      'private chat invitations reuse the existing invite without creating access',
      () async {
        await join();
        privateInvite = true;
        expect(await manager.inviteLink(), 'https://t.me/+fixture');
        expect(
          requests
              .where((r) => r.$1['@type'] == 'getSupergroupFullInfo')
              .single
              .$1['supergroup_id'],
          99,
        );
        expect(
          requests.any((r) => r.$1['@type'] == 'createChatInviteLink'),
          false,
        );
      },
    );
    test(
      'native closure releases the session instead of retrying a removed user',
      () async {
        await join();
        manager.handleMediaEvent({
          'session': manager.generation,
          'type': 'state',
          'state': 'closed',
        });
        await Future<void>.delayed(Duration.zero);
        expect(manager.phase, GroupCallPhase.ended);
        expect(manager.coordinator.occupied, false);
      },
    );
    test('RTMP does not enable camera or microphone', () async {
      await join();
      manager.store.updateCall({'is_rtmp_stream': true});
      await expectLater(manager.setVideo(true), throwsStateError);
      await expectLater(manager.setMuted(false), throwsStateError);
    });
  });
}
