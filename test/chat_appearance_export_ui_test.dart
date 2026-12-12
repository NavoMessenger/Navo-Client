import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_history_export.dart';
import 'package:navo/chat/chat_history_export_sheet.dart';
import 'package:navo/chat/conversation_appearance_picker.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/conversation_appearance.dart';

void main() {
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      'media selection submits the chosen types on ${platform.name}',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 780);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);

          ChatHistoryExportOptions? result;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      result = await showChatHistoryExportSheet(context);
                    },
                    child: const Text('Open export'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open export'));
          await tester.pumpAndSettle();
          expect(find.text('7/7'), findsOneWidget);
          await tester.tap(
            find.text(AppStrings.t(AppStringKeys.chatExportMedia)),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(
              CheckboxListTile,
              AppStrings.t(AppStringKeys.chatExportVoice),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('6/7'), findsOneWidget);
          await tester.tap(
            find.widgetWithText(
              NavoGlassButton,
              AppStrings.t(AppStringKeys.chatMenuExport),
            ),
          );
          await tester.pumpAndSettle();
          expect(result?.media, hasLength(6));
          expect(result?.media, isNot(contains(ChatExportMedia.voice)));
          expect(result?.maxMediaBytes, 100 * 1024 * 1024);
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  testWidgets(
    'selecting an emoji theme updates the current chat through TDLib',
    (tester) async {
      final commands = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('Open themes'),
                onPressed: () => showConversationAppearancePicker(
                  context,
                  chatId: 88,
                  permissions: const ConversationWallpaperPermissions(
                    peer: true,
                  ),
                  themes: const [
                    {'name': '💎', 'light_settings': {}},
                  ],
                  current: const ConversationAppearance(),
                  query: (request) async {
                    commands.add(request);
                    return {'@type': 'ok'};
                  },
                  onApplied: () async {},
                  canShareWallpaper: false,
                  hasLegacyWallpaper: false,
                  useThemeColors: true,
                  onThemeColorsChanged: (_) async {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open themes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('💎'));
      await tester.pumpAndSettle();
      expect(commands, [
        {
          '@type': 'setChatTheme',
          'chat_id': 88,
          'theme': {'@type': 'inputChatThemeEmoji', 'name': '💎'},
        },
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}
