import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_runtime.dart';

void main() {
  test(
    'startup account churn applies only the latest immutable device snapshot',
    () async {
      final initialized = Completer<void>();
      final applied = <(Map<String, String>, String?)>[];
      final runtime = PlusRuntime.forTesting(
        initializeRuntime: () => initialized.future,
        syncAccounts: (accounts, current) async =>
            applied.add((accounts, current)),
        syncRealtime: () async {},
      );
      final calls = <Future<void>>[
        runtime.updateDeviceAccounts({'old': 'Old'}, currentTelegramId: 'old'),
      ];
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 100; i++) {
        final accounts = {'latest': 'Name $i'};
        calls.add(
          runtime.updateDeviceAccounts(accounts, currentTelegramId: 'latest'),
        );
        accounts.clear();
      }
      expect(runtime.reconciliationSnapshot['accounts_pending'], 1);
      initialized.complete();
      await Future.wait(calls);
      expect(applied, hasLength(1));
      expect(applied.single.$1, {'latest': 'Name 99'});
      expect(applied.single.$2, 'latest');
      expect(runtime.reconciliationSnapshot['accounts_coalesced'], 99);
    },
  );

  test(
    'an active account operation finishes before one latest repair',
    () async {
      final active = Completer<void>();
      final applied = <String?>[];
      final runtime = PlusRuntime.forTesting(
        initializeRuntime: () async {},
        syncAccounts: (accounts, current) async {
          applied.add(current);
          if (current == 'first') await active.future;
        },
        syncRealtime: () async {},
      );
      final calls = <Future<void>>[
        runtime.updateDeviceAccounts({
          'first': 'First',
        }, currentTelegramId: 'first'),
      ];
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 100; i++) {
        calls.add(
          runtime.updateDeviceAccounts({
            'final': 'Final $i',
          }, currentTelegramId: 'final'),
        );
      }
      active.complete();
      await Future.wait(calls);
      expect(applied, ['first', 'final']);
      expect(runtime.reconciliationSnapshot['accounts_runs'], 2);
    },
  );
}
