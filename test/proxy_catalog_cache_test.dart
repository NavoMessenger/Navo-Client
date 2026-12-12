import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navo/settings/proxy_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

String catalogBody(String server) => jsonEncode({
  'proxies': [
    {
      'server': server,
      'port': 443,
      'secret': 'test-secret',
      'status': 'online',
    },
  ],
});

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ProxyCatalog.resetForTest();
  });

  test('fresh persisted catalog is reused without a network request', () async {
    SharedPreferences.setMockInitialValues({
      'navo.proxy.catalog.json': catalogBody('cached.example'),
      'navo.proxy.catalog.at': DateTime.now().toIso8601String(),
    });
    var requests = 0;
    final client = MockClient((_) async {
      requests += 1;
      return http.Response(catalogBody('network.example'), HttpStatus.ok);
    });

    final entries = await ProxyCatalog.fetch(client: client);

    expect(entries.single.config.server, 'cached.example');
    expect(requests, 0);
  });

  test('concurrent forced refreshes share one endpoint race', () async {
    final gate = Completer<void>();
    var requests = 0;
    final client = MockClient((_) async {
      requests += 1;
      await gate.future;
      return http.Response(catalogBody('network.example'), HttpStatus.ok);
    });

    final first = ProxyCatalog.fetch(force: true, client: client);
    await Future<void>.delayed(Duration.zero);
    final second = ProxyCatalog.fetch(force: true, client: client);
    gate.complete();

    final results = await Future.wait([first, second]);
    expect(results.every((entries) => entries.length == 1), isTrue);
    expect(requests, ProxyCatalog.catalogUrls.length);
  });

  test('proxy page uses cache on entry and reserves force for refresh', () {
    final source = File('lib/settings/proxy_view.dart').readAsStringSync();
    expect(source, contains('final catalogLoad = _loadCatalog();'));
    expect(source, contains('await _loadCatalog(force: true);'));
  });
}
