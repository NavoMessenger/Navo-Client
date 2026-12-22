import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/call/group/group_call_manager.dart';
import 'group_call_test.dart' show FakeEngine, participant;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeEngine engine;
  late GroupCallManager manager;
  late Map<String, dynamic> call;
  late List<Map<String, dynamic>> requests;
  late String response;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    engine = FakeEngine();
    requests = [];
    response = '{}';
    call = {
      'id': 5,
      'is_video_chat': true,
      'is_active': true,
      'scheduled_start_date': 0,
      'can_enable_video': true,
    };
    manager = GroupCallManager(
      coordinator: CallSessionCoordinator(),
      engine: engine,
      query: (request, client) async {
        requests.add(request);
        return switch (request['@type']) {
          'getGroupCall' => call,
          'joinVideoChat' ||
          'startGroupCallScreenSharing' => {'text': response},
          _ => {},
        };
      },
    );
  });
  tearDown(() async {
    await manager.leave();
    manager.dispose();
    await engine.stream.close();
    debugDefaultTargetPlatformOverride = null;
  });
  Future<void> join({int client = 41, int chat = -310}) => manager.join(
    accountSlot: 2,
    accountClientId: client,
    targetChatId: chat,
    callId: 5,
    hash: 'speaker',
  );

  for (final mismatch in [
    {'is_video_chat': false},
    {'is_video_chat': null},
    {'is_live_story': true},
    {'id': 9},
    {'scheduled_start_date': 1980000000},
  ]) {
    test(
      'video chat refuses $mismatch without sending join or leave',
      () async {
        call.addAll(mismatch);
        await expectLater(join(), throwsStateError);
        expect(requests.map((r) => r['@type']), ['getGroupCall']);
        expect(engine.calls, isNot(contains('create')));
        expect(manager.coordinator.occupied, isFalse);
      },
    );
  }

  test(
    'reused slot and unrelated chat cannot reopen another active call',
    () async {
      await join();
      await expectLater(join(client: 42), throwsStateError);
      await expectLater(join(chat: -311), throwsStateError);
      expect(manager.clientId, 41);
      expect(manager.chatId, -310);
    },
  );

  test('empty server payload cannot connect a native media session', () async {
    response = '';
    await expectLater(join(), throwsStateError);
    expect(engine.calls, isNot(contains('connect')));
    expect(requests.last['@type'], 'leaveGroupCall');
  });

  test('empty presentation reply tears down only sharing', () async {
    await join();
    manager.store.updateParticipant(
      participant(7, 'a', self: true)..['can_unmute_self'] = true,
    );
    response = '';
    await expectLater(
      manager.setSharing('display'),
      throwsA(isA<GroupCallSharingException>()),
    );
    expect(engine.calls, isNot(contains('connectPresentation')));
    expect(engine.calls.last, 'stopScreenShare');
    expect(requests.last['@type'], 'endGroupCallScreenSharing');
    expect(manager.sharing, isFalse);
    expect(manager.active, isTrue);
  });

  test('switch to a read-only broadcast releases native capture', () async {
    await join();
    manager.store.updateParticipant(
      participant(7, 'a', self: true)..['can_unmute_self'] = true,
    );
    await manager.setVideo(true);
    await manager.setSharing('display');
    manager.handleUpdate({
      '@type': 'updateGroupCall',
      'group_call': {...call, 'can_enable_video': false},
    });
    await Future<void>.delayed(Duration.zero);
    expect(manager.videoEnabled, isTrue);
    manager.handleUpdate({
      '@type': 'updateGroupCall',
      'group_call': {...call, 'is_rtmp_stream': true},
    });
    await Future<void>.delayed(Duration.zero);
    expect(manager.videoEnabled, isFalse);
    expect(manager.sharing, isFalse);
    expect(engine.calls.last, 'stop');
    expect(manager.active, isFalse);
  });
}
