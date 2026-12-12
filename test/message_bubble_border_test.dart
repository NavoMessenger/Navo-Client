import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_bubble_chrome.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final outgoing in [false, true]) {
      test('bubble border: $brightness outgoing=$outgoing', () {
        final decoration = messageBubbleDecoration(
          brightness: brightness,
          outgoing: outgoing,
          incomingColor: Colors.grey,
          outgoingPalette: OutgoingBubblePalette.derive(Colors.blue, brightness),
        );
        expect(decoration.border == null, brightness == Brightness.dark);
        expect(decoration.color, isNotNull);
        expect(decoration.borderRadius, isNotNull);
      });
    }
    test('attachment card border: $brightness', () {
      expect(messageCardDecoration(color: Colors.grey, brightness: brightness)
          .border == null, brightness == Brightness.dark);
    });
  }

  testWidgets('theme change removes the actual decorated surface stroke',
      (tester) async {
    Widget app(Brightness brightness) => MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Builder(builder: (context) => Container(
        key: const ValueKey('surface'),
        decoration: BoxDecoration(
          color: Colors.grey,
          border: messageSurfaceBorder(
            brightness: Theme.of(context).brightness,
            color: Colors.white,
          ),
        ),
      )),
    );
    await tester.pumpWidget(app(Brightness.light));
    BoxDecoration decoration() => tester.widget<Container>(
      find.byKey(const ValueKey('surface'))).decoration! as BoxDecoration;
    expect(decoration().border, isNotNull);
    await tester.pumpWidget(app(Brightness.dark));
    await tester.pumpAndSettle();
    expect(decoration().border, isNull);
  });
}
