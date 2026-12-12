import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_reports.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const request = {
    '@type': 'viewMessages',
    'chat_id': 1,
    'message_ids': [10],
    'force_read': true,
  };
  test(
    'in-flight commands coalesce; acknowledged commands are sent again',
    () async {
      var calls = 0;
      var response = Completer<Map<String, dynamic>>();
      final td = TdClient.forTesting(
        clients: {0: 10, 1: 20},
        query: (_, _) {
          calls++;
          return response.future;
        },
      );
      final reports = TdReports(td);
      final a = reports.send(10, request), b = reports.send(10, request);
      expect(calls, 1);
      response.complete({'@type': 'ok'});
      expect(await a, true);
      expect(await b, true);
      response = Completer()..complete({'@type': 'ok'});
      expect(await reports.send(10, request), true);
      expect(calls, 2);
    },
  );
  test(
    'failure and timeout permit retry; different accounts never coalesce',
    () async {
      final destinations = <int>[];
      final td = TdClient.forTesting(
        clients: {0: 10, 1: 20},
        query: (_, client) async {
          destinations.add(client);
          if (destinations.length == 1) throw TimeoutException('test');
          return {'@type': 'ok'};
        },
      );
      final reports = TdReports(td);
      expect(await reports.send(10, request), false);
      expect(await reports.send(10, request), true);
      expect(await reports.send(20, request), true);
      expect(destinations, [10, 10, 20]);
    },
  );
  test('overlapping view batches share only matching in-flight IDs', () async {
    final sent = <List<int>>[];
    final responses = <Completer<Map<String, dynamic>>>[];
    final td = TdClient.forTesting(
      clients: {0: 10},
      query: (r, _) {
        sent.add(List<int>.from(r['message_ids'] as List));
        final response = Completer<Map<String, dynamic>>();
        responses.add(response);
        return response.future;
      },
    );
    final reports = TdReports(td);
    final first = reports.send(10, {
      ...request,
      'message_ids': [1, 2],
    });
    final second = reports.send(10, {
      ...request,
      'message_ids': [2, 3],
    });
    expect(sent, [
      [1, 2],
      [3],
    ]);
    for (final response in responses) {
      response.complete({'@type': 'ok'});
    }
    expect(await first, true);
    expect(await second, true);
  });
  test('content reports capture account and reject after switching', () async {
    final requests = <Map<String, dynamic>>[];
    final td = TdClient.forTesting(
      clients: {0: 10, 1: 20},
      query: (r, _) async {
        requests.add(r);
        return {'@type': 'ok'};
      },
    );
    final owner = TdMediaReports(reports: TdReports(td));
    expect(await owner.opened(5, 7), true);
    expect(requests.single, {
      '@type': 'openMessageContent',
      'chat_id': 5,
      'message_id': 7,
    });
    td.activateForTesting(1);
    expect(await owner.opened(5, 8), false);
    expect(requests.length, 1);
  });
  test(
    'story open/close ordering survives close while open is pending',
    () async {
      final calls = <String>[];
      final opening = Completer<Map<String, dynamic>>();
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async {
          calls.add(r['@type'] as String);
          if (calls.length == 1) return opening.future;
          return {'@type': 'ok'};
        },
      );
      final story = TdStoryExposure(TdMediaReports(reports: TdReports(td)));
      final show = story.show(4, 2);
      await Future<void>.delayed(Duration.zero);
      final close = story.close();
      opening.complete({'@type': 'ok'});
      await Future.wait([show, close]);
      expect(calls, ['openStory', 'closeStory']);
    },
  );
  test(
    'story switching closes original account session even after account switch',
    () async {
      final calls = <(int, String, int)>[];
      final td = TdClient.forTesting(
        clients: {0: 10, 1: 20},
        query: (r, id) async {
          calls.add((id, r['@type'] as String, r['story_id'] as int));
          return {'@type': 'ok'};
        },
      );
      final story = TdStoryExposure(TdMediaReports(reports: TdReports(td)));
      await story.show(4, 2);
      await story.show(4, 3);
      td.activateForTesting(1);
      await story.close();
      expect(calls, [
        (10, 'openStory', 2),
        (10, 'closeStory', 2),
        (10, 'openStory', 3),
        (10, 'closeStory', 3),
      ]);
    },
  );
}
