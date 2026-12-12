import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/memory_budget_controller.dart';
import 'package:navo/media/shared_animation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'memory pressure uses compact cache budget and foreground restores it',
    () {
      final budget = MemoryBudgetController.shared;
      budget.restoreForegroundBudget();
      final foregroundBytes = budget.imageCacheBytes;

      budget.didHaveMemoryPressure();
      expect(budget.compact, isTrue);
      expect(budget.imageCacheBytes, lessThan(foregroundBytes));

      budget.restoreForegroundBudget();
      expect(budget.compact, isFalse);
      expect(budget.imageCacheBytes, foregroundBytes);
    },
  );

  test('root and message-window budgets stay bounded', () {
    // Actual navigator retention and protected stacks are covered by the
    // production-container widget tests, rather than an unused route constant.
    expect(MemoryBudgetController.maxRetainedTabs, 3);
    expect(MemoryBudgetController.maxBufferedMessages, 400);
  });

  test('image cache budgets are platform specific', () {
    final windows = MemoryBudgetController.budgetFor(TargetPlatform.windows);
    final macos = MemoryBudgetController.budgetFor(TargetPlatform.macOS);
    final android = MemoryBudgetController.budgetFor(TargetPlatform.android);
    final ios = MemoryBudgetController.budgetFor(TargetPlatform.iOS);

    expect(windows.foregroundImageBytes, 96 << 20);
    expect(macos.foregroundImageBytes, 64 << 20);
    expect(android.foregroundImageBytes, 48 << 20);
    expect(ios.compactImageBytes, 20 << 20);
    expect(macos.compactImageEntries, 160);
    expect(ios.compactImageEntries, 128);
  });

  test('foreground recovery waits for time and stable RSS samples', () {
    final budget = MemoryBudgetController.shared;
    budget.didHaveMemoryPressure();
    final started = DateTime(2026);
    budget.scheduleForegroundBudgetRestore(now: started);

    budget.recordStableMemorySample(
      rssBytes: 100,
      recoveryThresholdBytes: 200,
      now: started.add(const Duration(seconds: 40)),
    );
    budget.recordStableMemorySample(
      rssBytes: 100,
      recoveryThresholdBytes: 200,
      now: started.add(const Duration(seconds: 50)),
    );
    expect(budget.compact, isTrue);

    budget.recordStableMemorySample(
      rssBytes: 100,
      recoveryThresholdBytes: 200,
      now: started.add(const Duration(seconds: 60)),
    );
    expect(budget.compact, isFalse);
  });

  test('macOS minimize grace keeps the foreground image cache warm', () {
    final budget = MemoryBudgetController.shared;
    budget.restoreForegroundBudget();
    final foregroundBytes = budget.imageCacheBytes;

    budget.enterBackground();

    expect(budget.compact, isFalse);
    expect(budget.imageCacheBytes, foregroundBytes);
    expect(budget.lastPressureReason, 'background_grace');
  });

  test(
    'long hidden cache trim preserves foreground cadence on immediate return',
    () {
      final budget = MemoryBudgetController.shared;
      budget.restoreForegroundBudget();
      final bytes = budget.imageCacheBytes;
      budget.enterBackground();
      budget.trimBackgroundCaches();
      expect(budget.imageCacheBytes, lessThan(bytes));
      expect(
        budget.compact,
        isFalse,
        reason: 'routine background trim is not memory pressure',
      );
      expect(budget.severePressure, isFalse);
      budget.resumeForegroundActivity();
      expect(budget.imageCacheBytes, bytes);
      expect(AnimationResourceGovernor.shared.foreground, isTrue);
      expect(AnimationResourceGovernor.shared.frameRateFor(0), 30);
    },
  );

  test('routine mobile background pauses without compacting resources', () {
    final budget = MemoryBudgetController.shared;
    budget.restoreForegroundBudget();

    budget.enterBackground();

    expect(budget.compact, isFalse);
    expect(budget.severePressure, isFalse);
    expect(budget.lastPressureReason, 'background_grace');
    expect(AnimationResourceGovernor.shared.foreground, isFalse);
    budget.resumeForegroundActivity();
    expect(budget.severePressure, isFalse);
    expect(AnimationResourceGovernor.shared.foreground, isTrue);
    budget.restoreForegroundBudget();
  });

  test('foreground resume unblocks animations after memory pressure', () {
    final budget = MemoryBudgetController.shared;
    budget.restoreForegroundBudget();

    budget.didHaveMemoryPressure();
    expect(budget.compact, isTrue);
    expect(budget.severePressure, isTrue);
    expect(AnimationResourceGovernor.shared.severePressure, isTrue);

    budget.resumeForegroundActivity();

    expect(budget.compact, isTrue);
    expect(budget.severePressure, isFalse);
    expect(AnimationResourceGovernor.shared.foreground, isTrue);
    expect(AnimationResourceGovernor.shared.severePressure, isFalse);
    budget.restoreForegroundBudget();
  });

  test('long desktop background compacts without severe pressure', () async {
    final budget = MemoryBudgetController.shared;
    budget.restoreForegroundBudget();
    final foregroundBytes = budget.imageCacheBytes;

    await budget.recoverVisualResources(preserveWarmStaticImages: true);

    expect(budget.compact, isTrue);
    expect(budget.severePressure, isFalse);
    expect(budget.imageCacheBytes, lessThan(foregroundBytes));
    budget.restoreForegroundBudget();
  });
}
