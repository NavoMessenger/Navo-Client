import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/refresh_rate_scope.dart';
import 'package:navo/app/transition_coordinator.dart';

void main() {
  const channel = MethodChannel('navo/refresh_rate');
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <bool>[];
  var snapshots = 0;
  var nativeRate = 120.0;
  setUp(() {
    requests.clear();
    snapshots = 0;
    nativeRate = 120;
    RefreshRateDisplay.current.value = const {};
    RefreshRateDisplay.lastReport = const {};
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'setInteraction') requests.add(call.arguments as bool);
      if (call.method == 'snapshot') snapshots++;
      return <String, Object>{
        'systemHz': nativeRate,
        'displayToken': nativeRate.toInt(),
        'source': 'windows_nominal_mode',
      };
    });
  });
  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  Future<void> app(WidgetTester tester, {bool diagnostics = false}) =>
      tester.pumpWidget(
        RefreshRateScope(
          role: 'test',
          diagnostics: diagnostics,
          child: MaterialApp(
            home: ListView.builder(
              itemCount: 100,
              itemBuilder: (_, i) => SizedBox(height: 70, child: Text('$i')),
            ),
          ),
        ),
      );

  testWidgets('requests during input, releases after 500ms, no idle polling', (
    tester,
  ) async {
    await app(tester);
    await tester.pump();
    final initial = snapshots;
    await tester.pump(const Duration(seconds: 3));
    expect(snapshots, initial);
    expect(requests, isEmpty);
    final gesture = await tester.startGesture(const Offset(100, 100));
    await tester.pump();
    expect(requests, [true]);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 499));
    expect(requests, [true]);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(requests, [true, false]);
    expect(RefreshRateDisplay.lastReport, isEmpty);
    final count = snapshots;
    await tester.pump(const Duration(seconds: 3));
    expect(snapshots, count);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'new input cancels pending release, destruction always releases',
    (tester) async {
      await app(tester);
      final first = await tester.startGesture(const Offset(100, 100));
      await first.up();
      await tester.pump(const Duration(milliseconds: 300));
      final second = await tester.startGesture(const Offset(100, 100));
      await tester.pump(const Duration(milliseconds: 400));
      expect(requests, [true]);
      await second.up();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(requests.last, false);
    },
  );

  testWidgets('background releases immediately and clears stale pointers', (
    tester,
  ) async {
    await app(tester);
    final gesture = await tester.startGesture(const Offset(100, 100));
    await tester.pump();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(requests, [true, false]);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await gesture.up();
    await tester.pump();
    expect(requests.where((v) => v).length, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('active display changes update window-local native rate', (
    tester,
  ) async {
    await app(tester);
    final gesture = await tester.startGesture(const Offset(100, 100));
    await tester.pump();
    nativeRate = 165;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(RefreshRateDisplay.nativeHz, 165);
    await gesture.up();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('navigation requests high refresh and resumes after background', (
    tester,
  ) async {
    await app(tester);
    final token = TransitionCoordinator.shared.begin(TransitionKind.page);
    await tester.pump();
    expect(requests.last, true);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(requests.last, false);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(requests.last, true);
    TransitionCoordinator.shared.end(token);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(requests.last, false);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('ballistic scrolling keeps demand after pointer is released', (
    tester,
  ) async {
    await app(tester);
    await tester.fling(find.byType(ListView), const Offset(0, -500), 1600);
    await tester.pump(const Duration(milliseconds: 100));
    expect(requests.last, true);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(requests.last, false);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('missing native plugin leaves interaction operational', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await app(tester);
    await tester.tap(find.text('0'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(RefreshRateDisplay.nativeHz, isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
