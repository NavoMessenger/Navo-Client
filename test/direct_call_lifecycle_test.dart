import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:navo/call/call_manager.dart';
import 'package:navo/call/call_media_engine.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/chat/pending_voice_preview.dart';
import 'package:navo/call/call_connection_diagnostics.dart';

class Engine extends NoopCallMediaEngine {
  void Function(String)? connection;
  void Function(Uint8List)? signaling;
  Completer<void>? delivery;
  CallReadyConfig? config;
  Completer<void>? mutation;
  Completer<void>? release;
  bool failMutation = false;
  bool failStop = false;
  int stops = 0;
  int mutations = 0;
  Completer<void>? startup;
  final List<List<int>> received = [];
  @override
  set onConnectionState(void Function(String)? callback) =>
      connection = callback;
  @override
  set onSignalingData(void Function(Uint8List)? callback) =>
      signaling = callback;
  @override
  Future<void> start(CallReadyConfig value) async {
    config = value;
    await startup?.future;
  }

  @override
  Future<void> receiveSignaling(Uint8List bytes) async {
    received.add(bytes.toList());
    await delivery?.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    await release?.future;
    if (failStop) throw StateError('release failure');
  }

  @override
  Future<void> setMuted(bool muted) async {
    mutations++;
    await mutation?.future;
    if (failMutation) throw StateError('device_lost');
  }
}

Map<String, dynamic> ready(int id) => {
  '@type': 'updateCall',
  'call': {
    'id': id,
    'user_id': 7,
    'is_outgoing': true,
    'is_video': false,
    'state': {'@type': 'callStateReady', 'servers': [], 'emojis': []},
  },
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('shutdown stops media before Telegram acknowledges discard', () async {
    final discard = Completer<Map<String, dynamic>>();
    final engine = Engine();
    final manager = CallManager(
      engine: engine,
      diagnostics: CallConnectionDiagnostics(persist: false),
      coordinator: CallSessionCoordinator(),
      permission: (_) async => true,
      query: (args, _) async => switch (args['@type']) {
        'createCall' => {'@type': 'callId', 'id': 21},
        'discardCall' => discard.future,
        _ => <String, dynamic>{},
      },
    )..mediaAvailable = true;
    await manager.startCall(7, false);
    manager.handleUpdate(ready(21));
    await Future<void>.delayed(Duration.zero);
    final stopping = manager.prepareForShutdown();
    await Future<void>.delayed(Duration.zero);
    expect(engine.stops, 1);
    discard.complete({});
    await stopping;
    expect(engine.stops, 1);
    manager.dispose();
  });
  test(
    'TDLib CallId binds and replays ready received before response',
    () async {
      final created = Completer<Map<String, dynamic>>();
      final engine = Engine();
      final manager = CallManager(
        engine: engine,
        diagnostics: CallConnectionDiagnostics(persist: false),
        coordinator: CallSessionCoordinator(),
        permission: (_) async => true,
        query: (args, _) async =>
            args['@type'] == 'createCall' ? created.future : {},
      )..mediaAvailable = true;
      final start = manager.startCall(7, false);
      await Future<void>.delayed(Duration.zero);
      manager.handleUpdate(ready(99)); // Another call must not be replayed.
      manager.handleUpdate(ready(21));
      manager.handleUpdate({
        '@type': 'updateNewCallSignalingData',
        'call_id': 21,
        'data': base64.encode([1, 2]),
      });
      expect(engine.config, isNull);
      created.complete({'@type': 'callId', 'id': 21});
      await start;
      await Future<void>.delayed(Duration.zero);
      expect(manager.call!.callId, 21);
      expect(engine.config!.callId, 21);
      expect(engine.received, [
        [1, 2],
      ]);
      expect(manager.call!.phase, CallPhase.connecting);
      engine.connection!('connected');
      expect(manager.call!.phase, CallPhase.active);
      manager.end();
      manager.dispose();
    },
  );
  test(
    'unexpected createCall response fails rather than waiting forever',
    () async {
      final manager = CallManager(
        engine: Engine(),
        diagnostics: CallConnectionDiagnostics(persist: false),
        coordinator: CallSessionCoordinator(),
        permission: (_) async => true,
        query: (args, _) async =>
            args['@type'] == 'createCall' ? {'@type': 'call', 'id': 21} : {},
      )..mediaAvailable = true;
      await manager.startCall(7, false);
      expect(manager.call, isNull);
      expect(manager.mediaError, isNotNull);
      manager.dispose();
    },
  );
  test('failed release is retryable before another call takes media', () async {
    final engine = Engine();
    final manager = CallManager(
      engine: engine,
      diagnostics: CallConnectionDiagnostics(persist: false),
      coordinator: CallSessionCoordinator(),
      permission: (_) async => true,
      query: (args, _) async =>
          args['@type'] == 'createCall' ? {'@type': 'callId', 'id': 21} : {},
    )..mediaAvailable = true;
    await manager.startCall(7, false);
    engine.failStop = true;
    manager.end();
    await Future<void>.delayed(Duration.zero);
    expect(manager.mediaError, isNotNull);
    await manager.startCall(7, false);
    expect(manager.call, isNull);
    engine.failStop = false;
    await manager.startCall(7, false);
    expect(manager.call, isNotNull);
    expect(
      manager.diagnostics.entries.any(
        (e) => e['stage'] == 'release_retry_completed',
      ),
      true,
    );
    manager.end();
    manager.dispose();
  });
  test(
    'send ACK errors are visible and late errors cannot end the next call',
    () async {
      final pending = <Completer<Map<String, dynamic>>>[];
      final diagnostics = CallConnectionDiagnostics(persist: false);
      final engine = Engine();
      final manager = CallManager(
        engine: engine,
        diagnostics: diagnostics,
        coordinator: CallSessionCoordinator(),
        permission: (_) async => true,
        query: (args, _) async {
          if (args['@type'] == 'createCall')
            return {'@type': 'callId', 'id': 21};
          if (args['@type'] == 'sendCallSignalingData') {
            final c = Completer<Map<String, dynamic>>();
            pending.add(c);
            return c.future;
          }
          return {};
        },
      )..mediaAvailable = true;
      await manager.startCall(7, false);
      engine.signaling!(Uint8List.fromList([1, 2, 3]));
      pending[0].complete({
        '@type': 'error',
        'code': 500,
        'message': 'secret-not-for-diagnostics',
      });
      await Future<void>.delayed(Duration.zero);
      expect(manager.call, isNull);
      expect(manager.mediaError, isNotNull);
      expect(
        diagnostics.entries
            .where((e) => e['stage'] == 'signaling_send_failed')
            .single['code'],
        500,
      );
      await manager.startCall(7, false);
      engine.signaling!(Uint8List.fromList([4]));
      manager.end();
      await Future<void>.delayed(Duration.zero);
      await manager.startCall(7, false);
      pending[1].complete({'@type': 'error', 'code': 400, 'message': 'old'});
      await Future<void>.delayed(Duration.zero);
      expect(manager.call, isNotNull);
      engine.signaling!(Uint8List.fromList([5]));
      pending[2].complete({'@type': 'ok'});
      await Future<void>.delayed(Duration.zero);
      expect(
        diagnostics.entries
            .where((e) => e['stage'] == 'signaling_acknowledged')
            .single['count'],
        1,
      );
      expect(
        jsonEncode(diagnostics.entries),
        isNot(contains('secret-not-for-diagnostics')),
      );
      expect(jsonEncode(diagnostics.entries), isNot(contains('data')));
      manager.end();
      manager.dispose();
    },
  );
  test(
    'packets arriving during drain cannot overtake earlier packets',
    () async {
      final engine = Engine()..delivery = Completer<void>();
      final manager = CallManager(
        engine: engine,
        diagnostics: CallConnectionDiagnostics(persist: false),
        coordinator: CallSessionCoordinator(),
        permission: (_) async => true,
        query: (args, _) async =>
            args['@type'] == 'createCall' ? {'@type': 'callId', 'id': 21} : {},
      )..mediaAvailable = true;
      await manager.startCall(7, false);
      void packet(int value) => manager.handleUpdate({
        '@type': 'updateNewCallSignalingData',
        'call_id': 21,
        'data': base64.encode([value]),
      });
      packet(1);
      packet(2);
      manager.handleUpdate(ready(21));
      await Future<void>.delayed(Duration.zero);
      expect(engine.received, [
        [1],
      ]);
      packet(3);
      engine.delivery!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(engine.received, [
        [1],
        [2],
        [3],
      ]);
      manager.end();
      manager.dispose();
    },
  );
  test(
    'early peer signaling survives unknown call ID and native startup',
    () async {
      final created = Completer<Map<String, dynamic>>();
      final engine = Engine()..startup = Completer<void>();
      final manager = CallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        permission: (_) async => true,
        query: (args, _) async =>
            args['@type'] == 'createCall' ? created.future : {},
      )..mediaAvailable = true;
      final start = manager.startCall(7, false);
      await Future<void>.delayed(Duration.zero);
      void packet(int id, int value) => manager.handleUpdate({
        '@type': 'updateNewCallSignalingData',
        'call_id': id,
        'data': base64.encode([value]),
      });
      packet(21, 1);
      packet(99, 9);
      created.complete({'@type': 'callId', 'id': 21});
      await start;
      manager.handleUpdate(ready(21));
      await Future<void>.delayed(Duration.zero);
      packet(21, 2);
      expect(engine.received, isEmpty);
      engine.startup!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(engine.received, [
        [1],
        [2],
      ]);
      packet(21, 3);
      packet(99, 9);
      await Future<void>.delayed(Duration.zero);
      expect(engine.received, [
        [1],
        [2],
        [3],
      ]);
      manager.end();
      packet(21, 4);
      expect(engine.received.length, 3);
      manager.dispose();
    },
  );
  test('permission result after hangup cannot create a call', () async {
    final permission = Completer<bool>();
    final requests = <String>[];
    final manager = CallManager(
      engine: Engine(),
      coordinator: CallSessionCoordinator(),
      permission: (_) => permission.future,
      query: (args, _) async {
        requests.add(args['@type'] as String);
        return {};
      },
    )..mediaAvailable = true;
    final start = manager.startCall(7, false);
    await Future<void>.delayed(Duration.zero);
    manager.end();
    permission.complete(true);
    await start;
    expect(requests, isNot(contains('createCall')));
    expect(manager.call, isNull);
    manager.dispose();
  });
  test(
    'signaling ready waits for native connection and ignores foreign call',
    () async {
      final engine = Engine();
      final manager = CallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        permission: (_) async => true,
        query: (args, _) async =>
            args['@type'] == 'createCall' ? {'@type': 'callId', 'id': 21} : {},
      )..mediaAvailable = true;
      await manager.startCall(7, false);
      manager.handleUpdate(ready(99));
      expect(engine.config, isNull);
      manager.handleUpdate(ready(21));
      await Future<void>.delayed(Duration.zero);
      expect(manager.call!.phase, CallPhase.connecting);
      expect(manager.call!.startedAt, isNull);
      engine.connection!('connected');
      expect(manager.call!.phase, CallPhase.active);
      final started = manager.call!.startedAt;
      engine.connection!('connecting');
      expect(manager.call!.phase, CallPhase.reconnecting);
      engine.connection!('connected');
      expect(manager.call!.startedAt, started);
      manager.end();
      manager.dispose();
    },
  );
  test('failed mute rolls back and duplicate mutation is suppressed', () async {
    final engine = Engine();
    final manager = CallManager(
      engine: engine,
      coordinator: CallSessionCoordinator(),
      permission: (_) async => true,
      query: (args, _) async =>
          args['@type'] == 'createCall' ? {'@type': 'callId', 'id': 21} : {},
    )..mediaAvailable = true;
    await manager.startCall(7, false);
    manager.handleUpdate(ready(21));
    await Future<void>.delayed(Duration.zero);
    engine.connection!('connected');
    engine.failMutation = true;
    engine.mutation = Completer<void>();
    final previous = engine.mutations;
    final mute = manager.setMuted(true);
    await manager.setMuted(true);
    expect(engine.mutations, previous + 1);
    expect(manager.busy, true);
    engine.mutation!.complete();
    await mute;
    expect(manager.isMuted, false);
    expect(manager.mediaError, isNotNull);
    expect(manager.busy, false);
    manager.end();
    manager.dispose();
  });
  test(
    'denied capture permissions produce listening-only configuration',
    () async {
      final engine = Engine();
      final requests = <Map<String, dynamic>>[];
      final manager = CallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        permission: (p) async {
          expect([Permission.microphone, Permission.camera], contains(p));
          return false;
        },
        query: (args, _) async {
          requests.add(args);
          return args['@type'] == 'createCall'
              ? {'@type': 'callId', 'id': 21}
              : {};
        },
      )..mediaAvailable = true;
      await manager.startCall(7, true);
      manager.handleUpdate(ready(21));
      await Future<void>.delayed(Duration.zero);
      expect(engine.config!.microphoneEnabled, false);
      expect(engine.config!.isVideo, false);
      expect(manager.isMuted, true);
      expect(
        requests.firstWhere((r) => r['@type'] == 'createCall')['is_video'],
        false,
      );
      manager.end();
      manager.dispose();
    },
  );
  test('media owner remains occupied until native release', () async {
    final engine = Engine()..release = Completer<void>();
    final coordinator = CallSessionCoordinator();
    final manager = CallManager(
      engine: engine,
      coordinator: coordinator,
      permission: (_) async => true,
      query: (args, _) async =>
          args['@type'] == 'createCall' ? {'@type': 'callId', 'id': 21} : {},
    )..mediaAvailable = true;
    await manager.startCall(7, false);
    manager.end();
    expect(coordinator.occupied, true);
    engine.release!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.occupied, false);
    manager.dispose();
  });
  test(
    'prepare media awaits interrupted recording; removed players are excluded',
    () async {
      final coordinator = CallSessionCoordinator();
      final pending = Completer<void>();
      final recorder = Object(), player = Object();
      var pauses = 0;
      coordinator.registerInterruption(recorder, () => pending.future);
      coordinator.registerInterruption(player, () async {
        pauses++;
      });
      coordinator.unregisterInterruption(player);
      var ready = false;
      final preparation = coordinator.prepareMedia().then((_) => ready = true);
      await Future<void>.delayed(Duration.zero);
      expect(ready, false);
      pending.complete();
      await preparation;
      expect(ready, true);
      expect(pauses, 0);
    },
  );
  test('unsent previews remain isolated by account client chat and topic', () {
    final store = PendingVoicePreviews();
    const a = (slot: 0, clientId: 1, chatId: 7, topicId: 0);
    const b = (slot: 0, clientId: 2, chatId: 7, topicId: 0);
    const c = (slot: 0, clientId: 1, chatId: 7, topicId: 99);
    const preview = PendingVoicePreview('/tmp/recording.ogg', 3);
    store.save(a, preview);
    expect(store.forScope(b), isEmpty);
    expect(store.forScope(c), isEmpty);
    expect(store.forScope(a).single, preview);
    store.remove(a, preview);
    expect(store.forScope(a), isEmpty);
  });
}
