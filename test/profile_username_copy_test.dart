import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/profile/peer_profile/profile_info_rows.dart';

void main() {
  for (final names in [
    ['ExampleBot'],
    ['First_Name', 'Alias'],
  ]) {
    testWidgets(
      'profile copy and open use the primary Navo URL for ${names.first}',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        final copied = <String>[];
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData')
            copied.add(call.arguments['text'] as String);
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        String? opened;
        final data = ProfileInfoRowData.publicUsernames(
          usernames: names,
          onOpen: (url) => opened = url,
        );
        expect(data.value, names.map((n) => '@$n').join(', '));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: ProfileInfoRow(data: data)),
          ),
        );
        final label = find.text('navo.social/${names.first}');
        expect(label, findsOneWidget);
        await tester.tap(find.byType(AppIcon));
        await tester.pump();
        expect(copied, ['https://navo.social/${names.first}']);
        expect(opened, isNull);
        await tester.tap(label);
        expect(opened, copied.single);
        await tester.pumpAndSettle(const Duration(seconds: 3));
      },
    );
  }
}
