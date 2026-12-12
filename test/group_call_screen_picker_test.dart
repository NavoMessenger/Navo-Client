import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/group/group_call_screen_picker.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/components/navo_glass_components.dart';

const sources = [
  {'id': 'd:1', 'name': 'Screen', 'isDisplay': true},
  {'id': 'w:2', 'name': 'Navo', 'isDisplay': false},
];

Future<void> openPicker(
  WidgetTester tester, {
  List<Map<String, dynamic>> items = sources,
  required Future<Uint8List?> Function(String, int) preview,
  required void Function(String?) onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Builder(
        builder: (context) => TextButton(
          child: const Text('Open'),
          onPressed: () async {
            onResult(
              await showDialog<String>(
                context: context,
                builder: (_) =>
                    GroupCallScreenPicker(sources: items, preview: preview),
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets(
    'hidden picker stops screenshots and resumes from lifecycle events',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var captures = 0;
      await openPicker(
        tester,
        preview: (_, _) async {
          captures++;
          return null;
        },
        onResult: (_) {},
      );
      await tester.pump();
      final initial = captures;
      expect(initial, greaterThan(0));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 10));
      expect(captures, initial);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(captures, greaterThan(initial));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('covered picker stops screenshots and rejects a late preview', (
    tester,
  ) async {
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    final pending = Completer<Uint8List?>();
    var captures = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (_, enabled, _) => TickerMode(
            enabled: enabled,
            child: GroupCallScreenPicker(
              sources: sources,
              preview: (_, width) async {
                captures++;
                if (width == 1120 && captures == 1) return pending.future;
                return null;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    visible.value = false;
    await tester.pump();
    final hidden = captures;
    pending.complete(null);
    await tester.pump(const Duration(seconds: 10));
    expect(captures, hidden);
    visible.value = true;
    await tester.pump();
    expect(captures, greaterThan(hidden));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'selecting a window waits for Share; cancellation does not share',
    (tester) async {
      final results = <String?>[];
      await openPicker(
        tester,
        preview: (_, _) async => null,
        onResult: results.add,
      );
      await tester.tap(find.byKey(const ValueKey('screen-source-w:2')));
      await tester.pump();
      expect(results, isEmpty);
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
      expect(results, ['w:2']);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(results, ['w:2', null]);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('empty sources disable Share and explain the empty state', (
    tester,
  ) async {
    await openPicker(
      tester,
      items: [],
      preview: (_, _) async => null,
      onResult: (_) {},
    );
    final button = tester.widget<NavoGlassButton>(
      find.widgetWithText(NavoGlassButton, 'Share'),
    );
    expect(button.onPressed, isNull);
    expect(find.text('No screens or windows available'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
  testWidgets(
    'changing source discards a pending preview and dismissal is safe',
    (tester) async {
      final pending = Completer<Uint8List?>();
      final requests = <String>[];
      await openPicker(
        tester,
        preview: (id, width) async {
          if (width == 1120) {
            requests.add(id);
            if (id == 'd:1') return pending.future;
          }
          return null;
        },
        onResult: (_) {},
      );
      await tester.tap(find.byKey(const ValueKey('screen-source-w:2')));
      await tester.pump();
      pending.complete(null);
      await tester.pump();
      expect(requests, ['d:1', 'w:2']);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(requests, ['d:1', 'w:2']);
      expect(tester.takeException(), isNull);
    },
  );
}
