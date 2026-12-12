import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/resource/resource_api.dart';

void main() {
  final oldUrl = ResourceApi.baseUrl, oldKey = ResourceApi.anonKey;
  setUp(() {
    ResourceApi.configure(
      baseUrl: 'https://example.invalid',
      anonKey: 'test-public',
    );
  });
  tearDown(() {
    ResourceApi.reportTransport?.close();
    ResourceApi.reportTransport = null;
    ResourceApi.configure(baseUrl: oldUrl, anonKey: oldKey);
  });
  test(
    'view, join and recent-view preserve their separate backend contracts',
    () async {
      final calls = <http.Request>[];
      ResourceApi.reportTransport = MockClient((r) async {
        calls.add(r);
        return http.Response('{"ok":true}', 200);
      });
      expect(
        await ResourceApi.reportEvent(entryDbId: 3, clientId: 'device-test'),
        true,
      );
      expect(
        await ResourceApi.reportEvent(
          entryDbId: 3,
          clientId: 'device-test',
          eventType: 'join',
        ),
        true,
      );
      expect(
        await ResourceApi.recordRecentView(
          entryDbId: 3,
          clientId: 'device-test',
          ownerTg: 12,
        ),
        true,
      );
      expect(calls.map((r) => r.url.path), [
        '/rest/v1/rpc/report_event',
        '/rest/v1/rpc/report_event',
        '/rest/v1/rpc/record_recent_view',
      ]);
      expect(jsonDecode(calls[0].body)['p_event_type'], 'view');
      expect(jsonDecode(calls[1].body)['p_event_type'], 'join');
      expect(jsonDecode(calls[2].body)['p_owner_tg'], 12);
      expect(
        calls.every((r) => jsonDecode(r.body)['p_client_id'] == 'device-test'),
        true,
      );
    },
  );
  test(
    'HTTP and application failure are visible and never auto retry',
    () async {
      var calls = 0;
      ResourceApi.reportTransport = MockClient((r) async {
        calls++;
        return http.Response(
          calls == 1 ? 'failure' : '{"ok":false}',
          calls == 1 ? 503 : 200,
        );
      });
      expect(await ResourceApi.reportEvent(entryDbId: 3), false);
      expect(calls, 1);
      expect(await ResourceApi.recordRecentView(entryDbId: 3), false);
      expect(calls, 2);
    },
  );
  test('offline configuration skips all reports', () async {
    ResourceApi.configure();
    ResourceApi.reportTransport = MockClient((_) async {
      fail('offline report was sent');
    });
    expect(await ResourceApi.reportEvent(entryDbId: 3), false);
    expect(await ResourceApi.recordRecentView(entryDbId: 3), false);
  });
}
