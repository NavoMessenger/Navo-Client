import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/terms_sheet.dart';

void main() {
  testWidgets('legal links fit a narrow terms sheet', (tester) async {
    tester.view.physicalSize = const Size(240, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTelegramTermsSheet(context),
              child: const Text('Open terms'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open terms'));
    await tester.pumpAndSettle();

    expect(find.text('www.navo.im/privacy.html'), findsOneWidget);
    expect(find.text('www.navo.im/terms.html'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
