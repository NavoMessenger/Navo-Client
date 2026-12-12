import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/plus/plus_auto_verification.dart';
import 'package:navo/plus/plus_legacy_cleanup.dart';
import 'package:navo/plus/plus_view.dart';

void main() {
  test('duplicate verification joins once and a cancelled operation cannot commit', () async {
    final flow = PlusAutoVerification();
    final gate = Completer<void>();
    var calls = 0, commits = 0;
    Future<void> action(void Function() check) async {
      calls++;
      await gate.future;
      check();
      commits++;
    }
    final first = flow.run(key: 1, isCurrent: () => true, action: action);
    final second = flow.run(key: 1, isCurrent: () => true, action: action);
    expect(identical(first, second), true);
    final rejected = expectLater(first, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    flow.cancel();
    gate.complete();
    await rejected;
    expect(calls, 1);
    expect(commits, 0);
    await flow.run(key: 1, isCurrent: () => true, action: (check) async {check();commits++;});
    expect(commits, 1);
  });
  test('timeout rejects late result and allows a fresh retry', () async {
    final flow = PlusAutoVerification();
    final gate = Completer<void>();
    var committed = false;
    await expectLater(flow.run(key: 1, isCurrent: () => true, timeout: const Duration(milliseconds: 10),
      action: (check) async {await gate.future;check();committed = true;}), throwsStateError);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(committed, false);
    await flow.run(key: 1, isCurrent: () => true, action: (check) async {check();});
  });
  test('account switch rejects an old verification before payment', () async {
    final flow = PlusAutoVerification();
    var account = 1, payments = 0;
    final gate = Completer<void>();
    final old = flow.run(key: 1, isCurrent: () => account == 1, action: (check) async {await gate.future;check();payments++;});
    final rejected = expectLater(old, throwsStateError);
    account = 2;gate.complete();await rejected;
    expect(payments, 0);
  });
  test('retirement preserves selected image and ordinary files', () async {
    final root = await Directory.systemTemp.createTemp('navo-retire-test');
    try {
      final selected = File('${root.path}/plus-wallpaper-current.png');await selected.writeAsBytes([1,2,3]);
      final unused = File('${root.path}/plus-wallpaper-unused.png');await unused.writeAsBytes([4]);
      final chat = File('${root.path}/chat.sqlite');await chat.writeAsString('keep');
      final old = File('${root.path}/navo_plus.sqlite');await old.writeAsString('remove');
      String? next;
      await PlusLegacyCleanup.clean(root, selected.path, (path) async {next=path;return true;});
      expect(await File(next!).readAsBytes(), [1,2,3]);
      expect(await selected.exists(), true);
      expect(await unused.exists(), false);
      expect(await old.exists(), false);
      expect(await chat.readAsString(), 'keep');
      await PlusLegacyCleanup.clean(root, next!, (_) async => false);
      expect(await selected.exists(), false);
      expect(await File(next!).exists(), true);
    } finally {await root.delete(recursive: true);}
  });
  testWidgets('buy is visible before verification, desktop exposes restore only', (tester) async {
    var buys=0, restores=0;
    Widget offer(bool supported) => MaterialApp(home: Scaffold(body: PlusOffer(
      active:false,sandbox:false,accountName:'Alice',price:r'$4.99',supported:supported,busy:false,
      discloseVerification:true,status:null,onBuy:()=>buys++,onRestore:()=>restores++,onRetry:(){},
    )));
    await tester.pumpWidget(offer(true));
    expect(find.textContaining(r'$4.99'), findsOneWidget);
    await tester.ensureVisible(find.byType(NavoGlassButton));
    await tester.tap(find.byType(NavoGlassButton));expect(buys,1);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(offer(false));
    expect(find.byType(NavoGlassButton), findsNothing);
    await tester.ensureVisible(find.widgetWithText(TextButton,plusText('plusRestoreEntitlement')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton,plusText('plusRestoreEntitlement')));expect(restores,1);
  });
}
