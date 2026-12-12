import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/network_path_reporter.dart';

const wifi = NetworkPath('networkTypeWiFi', 'wifi-A');
const otherWifi = NetworkPath('networkTypeWiFi', 'wifi-B');
const mobile = NetworkPath('networkTypeMobile', 'mobile');
const offline = NetworkPath('networkTypeNone', '');

class Harness {
  NetworkPath path = wifi;
  List<int> live = [1, 2];
  final calls = <(int, String)>[];
  final errors = <Object>[];
  final blocked = <int, Completer<void>>{};
  int changes = 0;
  Future<NetworkPath> Function()? readOverride;
  late final reporter = NetworkPathReporter(
    read: () => readOverride?.call() ?? Future.value(path),
    clients: () => live,
    report: (id, type) {
      calls.add((id, type));
      return blocked[id]?.future ?? Future.value();
    },
    changed: () => changes++,
    onError: errors.add,
  );
}

void main() {
  testWidgets('late failed acknowledgement cannot invalidate an A-B-A route', (tester) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    final first = Completer<void>();
    h.blocked[1] = first;
    h.reporter.observe(wifi);
    h.blocked.clear();
    h.reporter.observe(mobile);
    h.reporter.observe(wifi);
    first.completeError(StateError('late acknowledgement'));
    await tester.pump();
    h.reporter.observe(wifi);
    expect(h.calls.length, 6);
  });
  testWidgets('initial path reports once per client; ready resume is a no-op', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    await h.reporter.refresh();
    h.reporter.observe(wifi);
    await h.reporter.refresh();
    await tester.pump(const Duration(minutes: 1));
    expect(h.calls, [(1, 'networkTypeWiFi'), (2, 'networkTypeWiFi')]);
    expect(h.changes, 1);
  });

  testWidgets('same transport different default network reopens once', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.reporter.observe(wifi);
    h.reporter.observe(otherWifi);
    h.reporter.observe(otherWifi);
    expect(h.calls.length, 4);
    expect(h.reporter.generation, 2);
  });

  testWidgets('online invalidates pending offline confirmation', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.reporter.observe(wifi);
    h.path = offline;
    h.reporter.observe(offline);
    await tester.pump(const Duration(milliseconds: 300));
    h.path = mobile;
    h.reporter.observe(mobile);
    await tester.pump(const Duration(seconds: 1));
    expect(h.calls.where((c) => c.$2 == 'networkTypeNone'), isEmpty);
    expect(h.calls.length, 4);
  });

  testWidgets('confirmed offline and recovery each reported once', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.reporter.observe(wifi);
    h.path = offline;
    h.reporter.observe(offline);
    await tester.pump(const Duration(milliseconds: 600));
    h.reporter.observe(wifi);
    await tester.pump();
    expect(h.calls.map((c) => c.$2), [
      'networkTypeWiFi',
      'networkTypeWiFi',
      'networkTypeNone',
      'networkTypeNone',
      'networkTypeWiFi',
      'networkTypeWiFi',
    ]);
  });

  testWidgets('late offline read cannot overwrite a newer event', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.reporter.observe(wifi);
    final read = Completer<NetworkPath>();
    h.readOverride = () => read.future;
    h.reporter.observe(offline);
    await tester.pump(const Duration(milliseconds: 600));
    h.reporter.observe(mobile);
    read.complete(offline);
    await tester.pump();
    expect(h.calls.where((c) => c.$2 == 'networkTypeNone'), isEmpty);
  });

  testWidgets('read failure is not a disconnected state', (tester) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.reporter.observe(wifi);
    h.readOverride = () => Future.error(StateError('unavailable'));
    await h.reporter.refresh();
    expect(h.errors.length, 1);
    expect(h.calls.length, 2);
    expect(h.changes, 1);
  });

  testWidgets('slow client does not block new routes or other accounts', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.blocked[1] = Completer<void>();
    h.reporter.observe(wifi);
    h.reporter.observe(mobile);
    expect(h.calls, [
      (1, 'networkTypeWiFi'),
      (2, 'networkTypeWiFi'),
      (1, 'networkTypeMobile'),
      (2, 'networkTypeMobile'),
    ]);
    h.blocked[1]!.complete();
    await tester.pump();
  });

  testWidgets('new client inherits route without disturbing existing clients', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.reporter.observe(wifi);
    h.live.add(3);
    h.reporter.clientCreated(3);
    h.reporter.clientCreated(3);
    expect(h.calls.length, 3);
    expect(h.calls.last, (3, 'networkTypeWiFi'));
  });

  testWidgets('non-ready resume reasserts only specified active client', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    h.reporter.observe(wifi);
    final first = h.reporter.refresh(reassert: {1});
    final duplicateWake = h.reporter.refresh(reassert: {1});
    await Future.wait([first, duplicateWake]);
    expect(h.calls.length, 3);
    expect(h.reporter.generation, 1);
  });

  testWidgets('system event supersedes an in-flight resume read', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    final read = Completer<NetworkPath>();
    h.readOverride = () => read.future;
    final pending = h.reporter.refresh();
    h.readOverride = () => Future.value(mobile);
    await h.reporter.readEvent();
    read.complete(wifi);
    await pending;
    expect(h.calls, [(1, 'networkTypeMobile'), (2, 'networkTypeMobile')]);
  });

  testWidgets('failed report retries on a later event, not a timer', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.reporter.dispose);
    final report = Completer<void>();
    h.blocked[1] = report;
    h.reporter.observe(wifi);
    report.completeError(StateError('send'));
    await tester.pump();
    h.blocked.clear();
    await tester.pump(const Duration(minutes: 1));
    expect(h.calls.length, 2);
    h.reporter.observe(wifi);
    expect(h.calls.length, 3);
    expect(h.calls.last.$1, 1);
  });

  testWidgets('dispose rejects late reads and clears offline timer', (
    tester,
  ) async {
    final h = Harness();
    final read = Completer<NetworkPath>();
    h.readOverride = () => read.future;
    final pending = h.reporter.refresh();
    h.reporter.dispose();
    read.complete(wifi);
    await pending;
    expect(h.calls, isEmpty);
  });
}
