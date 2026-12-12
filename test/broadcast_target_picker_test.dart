import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_gateway.dart';
import 'package:navo/broadcast/broadcast_models.dart';
import 'package:navo/broadcast/broadcast_view.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PickerGateway extends TdBroadcastGateway {
  final requestedFolders = <int?>[];
  final result = Completer<List<Map<String, dynamic>>>();
  @override
  Future<Map<String, dynamic>> browse(
    int slot,
    Map<String, dynamic> request,
  ) async {
    if (request['@type'] == 'getMe') return {'id': 42};
    final rows = await result.future;
    switch (request['@type']) {
      case 'getChats':
        requestedFolders.add(
          (request['chat_list'] as Map)['chat_folder_id'] as int?,
        );
        return {'chat_ids': rows.map((r) => r['id']).toList()};
      case 'loadChats':
        throw BroadcastError('Not found', code: 404);
      case 'getChat':
        return rows.firstWhere((r) => r['id'] == request['chat_id']);
      case 'getUser':
        return {
          'id': request['user_id'],
          'type': {'@type': 'userTypeRegular'},
        };
      default:
        throw StateError('Unexpected request');
    }
  }
}

void main() {
  for (final narrow in [false, true]) {
    testWidgets(
      'folder names and selectable recipients (${narrow ? 'narrow large text' : 'desktop'})',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = narrow
            ? const Size(390, 844)
            : const Size(1200, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        final gateway = PickerGateway();
        await tester.pumpWidget(
          ChangeNotifierProvider<ThemeController>.value(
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
              home: BroadcastTargetPicker(
                slot: 1,
                kind: BroadcastKind.private,
                initial: const [],
                gateway: gateway,
                folders: const [
                  {
                    'id': 2,
                    'name': {
                      '@type': 'chatFolderName',
                      'text': {
                        '@type': 'formattedText',
                        'text': 'Personal',
                        'entities': [],
                      },
                    },
                  },
                  {'chat_folder_id': 3, 'title': 'Unread'},
                ],
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        gateway.result.complete([
          {
            'id': 10,
            'title': 'Alice',
            'type': {'@type': 'chatTypePrivate', 'user_id': 10},
          },
        ]);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Alice'), findsOneWidget);
        await tester.tap(find.text('Select all'));
        await tester.pump();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, true);
        await tester.tap(find.text('Invert'));
        await tester.pump();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, false);
        await tester.tap(find.text('Alice'));
        await tester.pump();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, true);
        await tester.tap(
          find.byWidgetPredicate((w) => w is DropdownButton<int?>),
        );
        await tester.pumpAndSettle();
        expect(find.text('Personal'), findsWidgets);
        expect(find.text('Unread'), findsWidgets);
        await tester.tap(find.text('Unread').last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(gateway.requestedFolders.last, 3);
        await tester.pumpWidget(const SizedBox());
        theme.dispose();
      },
    );
  }
  testWidgets(
    'empty private task explains group exclusion and returns to type choice',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final gateway = PickerGateway();
      gateway.result.complete([
        {
          'id': -20,
          'title': 'A group',
          'type': {'@type': 'chatTypeBasicGroup'},
        },
      ]);
      var changeKind = false;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => BroadcastTargetPicker(
                        slot: 1,
                        kind: BroadcastKind.private,
                        initial: const [],
                        gateway: gateway,
                        folders: const [],
                        onChangeKind: () => changeKind = true,
                      ),
                    ),
                  ),
                  child: const Text('Choose recipients'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Choose recipients'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Customer messages'), findsOneWidget);
      expect(find.text('No matching recipients in this range'), findsOneWidget);
      expect(
        find.textContaining('Groups, channels and bots are excluded.'),
        findsOneWidget,
      );
      expect(find.text('A group'), findsNothing);
      await tester.tap(find.text('Change task type'));
      await tester.pumpAndSettle();
      expect(changeKind, true);
      expect(find.text('Choose recipients'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );
}
