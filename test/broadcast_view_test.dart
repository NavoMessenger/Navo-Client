import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_controller.dart';
import 'package:navo/broadcast/broadcast_models.dart';
import 'package:navo/broadcast/broadcast_store.dart';
import 'package:navo/broadcast/broadcast_view.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import 'broadcast_controller_test.dart' show FakeGateway, message;

void main() {
  testWidgets(
    'embedded desktop detail renders truthful counts and manual handling',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('broadcast-view-');
      final store = BroadcastStore(sqlite3.openInMemory(), dir);
      final controller = BroadcastController(
        store: store,
        gateway: FakeGateway(),
        canExecute: (_) => true,
      );
      final task = BroadcastTask(
        id: 'a',
        slot: 1,
        userId: 42,
        accountName: 'Account A',
        kind: BroadcastKind.private,
        state: BroadcastTaskState.paused,
        title: 'Campaign',
        recipients: [
          BroadcastRecipient(
            BroadcastTarget(chatId: 10, title: 'Alice'),
            state: BroadcastRecipientState.uncertain,
            reason: 'uncertain',
          ),
        ],
      );
      store.save(task);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BroadcastDetail(
              controller: controller,
              id: 'a',
              embedded: true,
            ),
          ),
        ),
      );
      expect(find.text('Campaign'), findsOneWidget);
      expect(find.textContaining('Needs confirmation: 1'), findsOneWidget);
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Mark as checked'));
      await tester.tap(find.text('Mark as checked'));
      await tester.pump();
      expect(store.task('a')!.recipients.single.handled, true);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      store.close();
      dir.deleteSync(recursive: true);
    },
  );
  testWidgets('destroying the detail route does not destroy confirmed work', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('broadcast-view-');
    final store = BroadcastStore(sqlite3.openInMemory(), dir);
    final gateway = FakeGateway();
    final response = Completer<Map<String, dynamic>>();
    gateway.onSend = (_, _) => response.future;
    final controller = BroadcastController(
      store: store,
      gateway: gateway,
      canExecute: (_) => true,

      interval: Duration.zero,
    );
    final task = controller.create(
      slot: 1,
      userId: 42,
      accountName: 'Account A',
      kind: BroadcastKind.private,
    )..source = 'Hello';
    task.recipients.add(
      BroadcastRecipient(BroadcastTarget(chatId: 10, title: 'Alice')),
    );
    controller.saveDraft(task);
    await tester.runAsync(() async {
      await controller.start(await controller.prepare(task));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BroadcastDetail(
            controller: controller,
            id: task.id,
            embedded: true,
          ),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    response.complete(message(10, 123));
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && controller.workerActive(1); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    expect(
      store.task(task.id)!.recipients.single.state,
      BroadcastRecipientState.sent,
    );
    controller.dispose();
    store.close();
    dir.deleteSync(recursive: true);
  });
  for (final narrow in [true, false]) {
    testWidgets(
      'editor steps fit ${narrow ? 'narrow large text' : 'desktop'} and preserve drafts',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = narrow
            ? const Size(390, 844)
            : const Size(1200, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        final dir = Directory.systemTemp.createTempSync('broadcast-editor-');
        final store = BroadcastStore(sqlite3.openInMemory(), dir);
        final controller = BroadcastController(
          store: store,
          gateway: FakeGateway(),
          canExecute: (_) => true,
        );
        final task = controller.create(
          slot: 1,
          userId: 42,
          accountName: 'Account A',
          kind: BroadcastKind.private,
        )..source = 'Hello';
        task.recipients.add(
          BroadcastRecipient(BroadcastTarget(chatId: 10, title: 'Alice')),
        );
        controller.saveDraft(task);
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: narrow ? ThemeData.dark() : ThemeData.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(narrow ? 1.6 : 1),
                  highContrast: narrow,
                  disableAnimations: narrow,
                ),
                child: child!,
              ),
              home: BroadcastEditor(controller: controller, task: task),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('Alice'), findsOneWidget);
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final preview = find.text('Check and preview');
        await tester.tap(preview.last);
        await tester.pumpAndSettle();
        expect(find.text('Start sending'), findsOneWidget);
        expect(find.text('Alice'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        expect(store.task(task.id)!.source, 'Hello');
        controller.dispose();
        store.close();
        dir.deleteSync(recursive: true);
        theme.dispose();
      },
    );
  }
}
