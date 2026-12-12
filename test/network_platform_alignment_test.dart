import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/connection_status.dart';
import 'package:navo/tdlib/network_path_reporter.dart';

void main() {
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('${platform.name} uses the macOS event/report sequence', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        var results = [ConnectivityResult.wifi];
        final calls = <(int, String)>[];
        final clients = [1];
        final reporter = NetworkPathReporter(
          read: () async => ConnectionStatus.pathFromConnectivity(results),
          clients: () => clients,
          report: (id, type) async {
            calls.add((id, type));
          },
          changed: () {},
          onError: (error) => fail('$error'),
        );
        addTearDown(reporter.dispose);
        await reporter.refresh();
        results = [ConnectivityResult.wifi, ConnectivityResult.wifi];
        await reporter.readEvent();
        await reporter.refresh(); // ready foreground: no additional report
        results = [ConnectivityResult.none];
        await reporter.readEvent();
        await tester.pump(const Duration(milliseconds: 300));
        results = [ConnectivityResult.mobile];
        await reporter.readEvent();
        await tester.pump(const Duration(milliseconds: 600));
        clients.add(2);
        reporter.clientCreated(2);
        await reporter.refresh(reassert: {2});
        results = [ConnectivityResult.none];
        await reporter.readEvent();
        await tester.pump(const Duration(milliseconds: 600));
        expect(calls, [
          (1, 'networkTypeWiFi'),
          (1, 'networkTypeMobile'),
          (2, 'networkTypeMobile'),
          (2, 'networkTypeMobile'),
          (1, 'networkTypeNone'),
          (2, 'networkTypeNone'),
        ]);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  test('transport order/duplicates do not change the route', () {
    final first = ConnectionStatus.pathFromConnectivity([
      ConnectivityResult.vpn,
      ConnectivityResult.wifi,
      ConnectivityResult.wifi,
    ]);
    final second = ConnectionStatus.pathFromConnectivity([
      ConnectivityResult.wifi,
      ConnectivityResult.vpn,
    ]);
    expect(first.sameRoute(second), true);
    expect(first.type, 'networkTypeWiFi');
    expect(
      ConnectionStatus.pathFromConnectivity([ConnectivityResult.ethernet]).type,
      'networkTypeWiFi',
    );
  });

  test('Apple VPN supplement only changes identity, not network type', () {
    final normal = ConnectionStatus.pathFromConnectivity([
      ConnectivityResult.wifi,
    ]);
    final tunnel = ConnectionStatus.pathFromConnectivity([
      ConnectivityResult.wifi,
    ], vpnFingerprint: 'test-tunnel');
    expect(normal.type, tunnel.type);
    expect(normal.sameRoute(tunnel), false);
    expect(
      ConnectionStatus.pathFromConnectivity([
        ConnectivityResult.none,
      ], vpnFingerprint: 'test-tunnel').identity,
      isEmpty,
    );
  });

  test('no custom Android network channel remains registered', () {
    expect(
      File(
        'android/app/src/main/kotlin/im/navo/app/NetworkPathPlugin.kt',
      ).existsSync(),
      false,
    );
    final activity = File(
      'android/app/src/main/kotlin/im/navo/app/MainActivity.kt',
    ).readAsStringSync();
    final status = File('lib/tdlib/connection_status.dart').readAsStringSync();
    expect(activity, isNot(contains('NetworkPathPlugin')));
    expect(status, isNot(contains('navo/network_path')));
    expect(status, contains('_connectivity.onConnectivityChanged.listen'));
  });
}
