import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/macos_render_target_retirement.dart';
import 'package:navo/app/transition_coordinator.dart';

class _IdleRetirement extends MacosRenderTargetRetirement {
  _IdleRetirement(super.visible) : super(watchIdle: true);

  int attempts = 0;
  bool Function()? stillIdle;

  @override
  Future<void> retireOffscreenWhile(bool Function() canContinue) async {
    if (canContinue()) {
      attempts++;
      stillIdle = canContinue;
    }
  }
}

void main() {
  testWidgets('one idle pass per quiet window, interrupted by new work', (
    tester,
  ) async {
    var visible = true;
    final retirement = _IdleRetirement(() => visible);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(retirement.attempts, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(retirement.attempts, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(retirement.stillIdle!(), isTrue);
    await tester.pump(const Duration(seconds: 30));
    expect(retirement.attempts, 1);

    tester.binding.scheduleFrame();
    expect(retirement.stillIdle!(), isFalse);
    await tester.pump();
    visible = false;
    await tester.pump(const Duration(seconds: 4));
    expect(retirement.attempts, 1);
    visible = true;
    tester.binding.scheduleFrame();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(retirement.attempts, 2);
    retirement.dispose();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('dispose cancels the idle timer and pending observer', (
    tester,
  ) async {
    final retirement = _IdleRetirement(() => true);
    await tester.pumpWidget(const SizedBox.shrink());
    retirement.dispose();
    await tester.pump(const Duration(seconds: 5));
    expect(retirement.attempts, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets(
    'offscreen retirement runs once without scheduling window frames',
    (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final retirement = MacosRenderTargetRetirement(() => false);
      addTearDown(retirement.dispose);
      var checks = 0;
      var duplicateChecks = 0;
      await tester.runAsync(() async {
        final retirementRun = retirement.retireOffscreenWhile(() {
          checks++;
          return true;
        });
        await retirement.retireOffscreenWhile(() {
          duplicateChecks++;
          return true;
        });
        await retirementRun;
      });

      expect(checks, 7);
      expect(duplicateChecks, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets('offscreen retirement stops when a window returns', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final retirement = MacosRenderTargetRetirement(() => false);
    addTearDown(retirement.dispose);
    var hidden = true;
    var checks = 0;
    await tester.runAsync(() async {
      final retirementRun = retirement.retireOffscreenWhile(() {
        checks++;
        return hidden;
      });
      hidden = false;
      await retirementRun;
    });

    expect(checks, 3);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('idle resize schedules only the bounded trailing frames', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final retirement = MacosRenderTargetRetirement(() => true);
    addTearDown(retirement.dispose);
    addTearDown(tester.view.resetPhysicalSize);

    tester.view.physicalSize = const Size(1200, 800);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pump(const Duration(milliseconds: 160));
    for (var i = 0; i < 4; i++) {
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
    }
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('natural frames satisfy retirement without a trailing burst', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final retirement = MacosRenderTargetRetirement(() => true);
    addTearDown(retirement.dispose);
    final motion = TransitionCoordinator.shared;
    final token = motion.begin(TransitionKind.page);
    motion.end(token);

    for (var i = 0; i < 6; i++) {
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('overlapping transitions and hidden windows stop retirement', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    var visible = true;
    final retirement = MacosRenderTargetRetirement(() => visible);
    addTearDown(retirement.dispose);
    final motion = TransitionCoordinator.shared;
    final first = motion.begin(TransitionKind.page);
    final second = motion.begin(TransitionKind.drawer);
    motion.end(first);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.binding.hasScheduledFrame, isFalse);

    motion.end(second);
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.binding.hasScheduledFrame, isTrue);
    visible = false;
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
