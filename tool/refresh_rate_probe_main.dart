// Isolated engine baseline: does not initialize TDLib, preferences or accounts.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:window_manager/window_manager.dart';

import 'package:navo/app/refresh_rate_scope.dart';
import 'package:navo/app/transition_coordinator.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isMacOS || Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.show();
    await windowManager.focus();
  }
  runApp(
    RefreshRateScope(
      role: 'probe',
      diagnostics: true,
      child: MaterialApp(
        navigatorObservers: [MotionNavigatorObserver()],
        home: const _Probe(),
      ),
    ),
  );
}

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with WidgetsBindingObserver {
  int _foregroundRevision = 0;
  final _scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Explicit, test-only workload. Production never imports this entrypoint.
    if (const bool.fromEnvironment('NAVO_REFRESH_PROBE_AUTOSCROLL') ||
        Platform.environment['NAVO_REFRESH_PROBE_AUTOSCROLL'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
    }
  }

  Future<void> _run() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    for (var i = 0; i < 3 && mounted; i++) {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (mounted &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        debugPrint('[navo-probe] foreground_timeout automatic_run_aborted');
        return;
      }
      final revision = _foregroundRevision;
      final duration = Stopwatch()..start();
      final target = i.isEven ? 24000.0 : 0.0;
      debugPrint('[navo-probe] run=${i + 1} start');
      await _scroll.animateTo(
        target,
        duration: const Duration(seconds: 30),
        curve: Curves.linear,
      );
      if (revision != _foregroundRevision ||
          duration.elapsedMilliseconds < 29500 ||
          (_scroll.offset - target).abs() > 1) {
        debugPrint('[navo-probe] run=${i + 1} interrupted not_accepted');
        return;
      }
      debugPrint('[navo-probe] run=${i + 1} end');
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    if (!mounted) return;
    final idleRevision = _foregroundRevision;
    final idleStartedInForeground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    var idleFrames = 0;
    void count(List<FrameTiming> frames) {
      idleFrames += frames.length;
    }

    SchedulerBinding.instance.addTimingsCallback(count);
    await Future<void>.delayed(const Duration(minutes: 2));
    SchedulerBinding.instance.removeTimingsCallback(count);
    debugPrint(
      '[navo-probe] idle_seconds=120 idle_engine_frames=$idleFrames accepted=${idleStartedInForeground && idleRevision == _foregroundRevision} complete',
    );
    // Leave the test window available for manual transitions/cross-screen tests.
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foregroundRevision++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Refresh rate probe')),
    body: ListView.builder(
      controller: _scroll,
      itemCount: 2000,
      itemExtent: 64,
      itemBuilder: (context, index) => ListTile(
        title: Text('Row $index'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('Transition probe')),
              body: const Center(
                child: Text('Return to test the reverse transition'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
