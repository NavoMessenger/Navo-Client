import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_navigator.dart';

void main() {
  testWidgets('switch removes root routes, not only the home page', (tester) async {
    Widget app(int slot) => MaterialApp(
      navigatorKey: appNavigatorKeyForAccount(slot),
      home: Text('account $slot'),
    );
    await tester.pumpWidget(app(0));
    final firstKey = appNavigatorKey;
    final firstNavigator = firstKey.currentState!;
    unawaited(firstNavigator.push(MaterialPageRoute<void>(
      builder: (_) => const Text('old account reply'),
    )));
    await tester.pumpAndSettle();
    expect(find.text('old account reply'), findsOneWidget);

    // Ordinary theme/locale rebuilds must preserve the current route.
    await tester.pumpWidget(app(0));
    await tester.pumpAndSettle();
    expect(appNavigatorKey, same(firstKey));
    expect(find.text('old account reply'), findsOneWidget);

    await tester.pumpWidget(app(1));
    await tester.pumpAndSettle();
    expect(find.text('old account reply'), findsNothing);
    expect(find.text('account 1'), findsOneWidget);
    expect(firstNavigator.mounted, isFalse);
    expect(appNavigatorKey.currentState!.canPop(), isFalse);

    await tester.pumpWidget(app(0));
    await tester.pumpAndSettle();
    expect(appNavigatorKey, isNot(same(firstKey)));
    expect(find.text('account 0'), findsOneWidget);
    expect(appNavigatorKey.currentState!.canPop(), isFalse);
  });

  testWidgets('rapid A-B-A never revives the original stack', (tester) async {
    Widget app(int slot) => MaterialApp(
      navigatorKey: appNavigatorKeyForAccount(slot),
      home: Text('account $slot'),
    );
    await tester.pumpWidget(app(5));
    final oldKey = appNavigatorKey;
    unawaited(oldKey.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => const Text('private old page'),
    )));
    await tester.pumpAndSettle();
    appNavigatorKeyForAccount(6);
    await tester.pumpWidget(app(5));
    await tester.pumpAndSettle();
    expect(appNavigatorKey, isNot(same(oldKey)));
    expect(find.text('private old page'), findsNothing);
    expect(find.text('account 5'), findsOneWidget);
  });
}
