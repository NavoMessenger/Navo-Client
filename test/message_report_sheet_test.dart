import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chat/message_report.dart';
import 'package:navo/chat/message_report_sheet.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_theme_bridge.dart';

Widget _host(Widget child) => glass.LiquidGlassWidgets.wrap(
  theme: buildGlassThemeData(
    GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
  ),
  child: MaterialApp(
    theme: ThemeData(extensions: [AppColors.light]),
    home: Scaffold(body: child),
  ),
);

void main() {
  testWidgets('chat report waits for server options before reporting success', (
    tester,
  ) async {
    final requests = <Map<String, dynamic>>[];
    bool? submitted;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              submitted = await showChatReportFlow(
                context,
                chatId: 42,
                query: (request) async {
                  requests.add(request);
                  return requests.length == 1
                      ? {
                          '@type': 'reportChatResultOptionRequired',
                          'title': 'Choose a reason',
                          'options': [
                            {'id': 'AQ==', 'text': 'Spam'},
                          ],
                        }
                      : {'@type': 'reportChatResultOk'};
                },
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(submitted, isNull);
    expect(requests.single['option_id'], '');
    expect(requests.single['message_ids'], isEmpty);
    expect(requests.single.containsKey('reason'), isFalse);
    expect(requests.single.containsKey('sender_id'), isFalse);
    await tester.tap(find.text('Spam'));
    await tester.pumpAndSettle();
    expect(requests.last['option_id'], 'AQ==');
    expect(submitted, isTrue);
  });

  testWidgets('option sheet preserves server title, order, and selected id', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showMessageReportOptionSheet(
                context,
                title: 'SERVER REPORT TITLE',
                options: const [
                  MessageReportOption(id: 'first', text: 'First reason'),
                  MessageReportOption(id: 'second', text: 'Second reason'),
                ],
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('SERVER REPORT TITLE'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('First reason')).dy,
      lessThan(tester.getTopLeft(find.text('Second reason')).dy),
    );

    await tester.tap(find.text('Second reason'));
    await tester.pumpAndSettle();
    expect(selected, 'second');
  });

  testWidgets('required details cannot submit empty text', (tester) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showMessageReportTextSheet(context, isOptional: false),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavoGlassButton>(find.byType(NavoGlassButton)).onPressed,
      isNull,
    );

    await tester.enterText(find.byType(TextField), 'Useful details');
    await tester.pump();
    expect(
      tester.widget<NavoGlassButton>(find.byType(NavoGlassButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets('optional details can be skipped with an empty result', (
    tester,
  ) async {
    String? result = 'unset';
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showMessageReportTextSheet(
                context,
                isOptional: true,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(result, '');
  });
}
