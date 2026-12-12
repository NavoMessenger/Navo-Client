import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_reports.dart';
import 'package:navo/tdlib/td_presence_reporter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'foreground/background presence commands are ordered and account scoped',
    () async {
      final calls = <(int, bool)>[];
      final first = Completer<Map<String, dynamic>>();
      final td = TdClient.forTesting(
        clients: {0: 10, 1: 20},
        query: (r, id) async {
          calls.add((id, (r['value'] as Map)['value'] as bool));
          if (calls.length == 1) return first.future;
          return {'@type': 'ok'};
        },
      );
      final presence = TdPresenceReporter(TdReports(td));
      presence.start();
      addTearDown(presence.dispose);
      td.applyUpdateForTesting({
        '@type': 'updateAuthorizationState',
        '@client_id': 10,
        'authorization_state': {'@type': 'authorizationStateReady'},
      });
      presence.setForeground(true);
      await Future<void>.delayed(Duration.zero);
      presence.setForeground(false);
      first.complete({'@type': 'ok'});
      await presence.settle();
      expect(calls, [(10, true), (10, false)]);
      td.applyUpdateForTesting({
        '@type': 'updateAuthorizationState',
        '@client_id': 20,
        'authorization_state': {'@type': 'authorizationStateReady'},
      });
      td.activateForTesting(1);
      presence.setForeground(true);
      await presence.settle();
      expect(calls.last, (20, true));
      expect(calls.where((c) => c == (10, true)).length, 1);
    },
  );
  test(
    'failed presence is retried by a subsequent lifecycle event only',
    () async {
      var calls = 0;
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async {
          calls++;
          if (calls == 1) throw StateError('offline');
          return {'@type': 'ok'};
        },
      );
      final presence = TdPresenceReporter(TdReports(td));
      presence.start();
      addTearDown(presence.dispose);
      td.applyUpdateForTesting({
        '@type': 'updateAuthorizationState',
        '@client_id': 10,
        'authorization_state': {'@type': 'authorizationStateReady'},
      });
      presence.setForeground(true);
      await presence.settle();
      expect(calls, 1);
      presence.setForeground(true);
      await presence.settle();
      expect(calls, 2);
    },
  );
}
