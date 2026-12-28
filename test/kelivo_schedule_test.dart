// Scheduling, interrupted runs and the editable tools available to assistants.
import 'dart:io';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter_test/flutter_test.dart';
import '../packages/kelivo_client/test/core/services/desktop_scheduled_tasks_test.dart'
    as f0;
import '../packages/kelivo_client/test/core/services/prepared_scheduled_tasks_test.dart'
    as f1;
import '../packages/kelivo_client/test/core/services/scheduled_task_store_test.dart'
    as f2;
import '../packages/kelivo_client/test/core/services/tools/built_in_tool_catalog_test.dart'
    as f3;

void main() {
  group('desktop_scheduled_tasks', () {
    setUp(() {
      final owner = ClientAccess(
        directory: Directory.systemTemp,
        namespace: 'offline-schedule',
        isCurrent: () => true,
        reserve: () => false,
      )..activate();
      addTearDown(owner.revoke);
    });
    f0.main();
  });
  group('prepared_scheduled_tasks', f1.main);
  group('scheduled_task_store', f2.main);
  group('built_in_tool_catalog', f3.main);
}
