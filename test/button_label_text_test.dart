import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/button_label_text.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget host(String text, {TextScaler scaler = TextScaler.noScaling}) {
    return MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: scaler),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 80,
            child: ButtonLabelText(
              text,
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('short text renders without ShaderMask', (tester) async {
    await tester.pumpWidget(host('OK'));
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('OK'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long text applies right-edge fade ShaderMask', (tester) async {
    await tester.pumpWidget(
      host('Very long button label that cannot fit in eighty pixels'),
    );
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(find.textContaining('cannot fit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RTL layout does not crash', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: SizedBox(
                width: 60,
                child: ButtonLabelText(
                  'A very long label that must still fade',
                  style: TextStyle(fontSize: 14),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text scaling does not crash', (tester) async {
    await tester.pumpWidget(
      host(
        'Scaling long label text should not overflow the layout',
        scaler: const TextScaler.linear(2),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
