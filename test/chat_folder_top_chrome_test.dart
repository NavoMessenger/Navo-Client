import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/chat_folder_tabs.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final width in [320.0, 393.0, 430.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'Android folders stay compact and tappable at width=$width scale=$scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 1000);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          SharedPreferences.setMockInitialValues({});
          final theme = ThemeController(await SharedPreferences.getInstance());
          addTearDown(theme.dispose);
          var selections = 0, edits = 0;
          const folders = [
            ChatFilterOption(title: '全部'),
            ChatFilterOption(title: '私聊', folderId: 1),
          ];
          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: theme,
              child: MaterialApp(
                theme: ThemeData(extensions: [AppColors.light]),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 1000),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Scaffold(
                    body: Align(
                      alignment: Alignment.topCenter,
                      child: ChatFolderTabs(
                        filters: folders,
                        selected: folders.first,
                        integratedTopChrome: true,
                        onSelect: (_) => selections++,
                        onEditFolders: () => edits++,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final bar = tester.getRect(find.byType(ChatFolderTabs));
          expect(bar.height, scale == 1 ? 40 : 48);
          final label = tester.getRect(find.text('全部'));
          expect(label.top, greaterThanOrEqualTo(bar.top));
          expect(label.bottom, lessThanOrEqualTo(bar.bottom));
          await tester.tapAt(Offset(label.center.dx, bar.top + 1));
          final edit = tester.getRect(
            find.byKey(const ValueKey('chat-folder-edit-button')),
          );
          expect(edit.size, const Size(40, 40));
          await tester.tapAt(Offset(edit.center.dx, edit.top + 1));
          expect(selections, 1);
          expect(edits, 1);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  for (final preset in ['powerSave', 'standard', 'immersive']) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'integrated mobile folders use one soft selection surface in $preset ${brightness.name}',
        (tester) async {
          SharedPreferences.setMockInitialValues({'glassPreset.v2': preset});
          final theme = ThemeController(await SharedPreferences.getInstance());
          addTearDown(theme.dispose);
          const folders = [
            ChatFilterOption(title: 'All'),
            ChatFilterOption(title: 'Private', folderId: 1),
          ];

          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: theme,
              child: MaterialApp(
                theme: ThemeData(
                  brightness: brightness,
                  extensions: [
                    brightness == Brightness.dark
                        ? AppColors.dark
                        : AppColors.light,
                  ],
                ),
                home: Scaffold(
                  body: ChatFolderTabs(
                    filters: folders,
                    selected: folders.first,
                    integratedTopChrome: true,
                    onSelect: _ignoreFilter,
                  ),
                ),
              ),
            ),
          );

          BoxDecoration decoration(String key) =>
              tester
                      .widget<AnimatedContainer>(find.byKey(ValueKey(key)))
                      .decoration!
                  as BoxDecoration;
          final selected = decoration('chat-folder-top--1-All');
          final idle = decoration('chat-folder-top--1-Private');

          expect(
            selected.borderRadius,
            BorderRadius.circular(AppRadius.control),
          );
          expect(selected.color?.a, greaterThan(0));
          expect(idle.color?.a, 0);
          expect(selected.border, isNull);
          expect(idle.border, isNull);
          expect(
            selected.border,
            isNot(
              isA<Border>().having(
                (border) => border.bottom.width,
                'bottom underline width',
                2,
              ),
            ),
          );
        },
      );
    }
  }
}

void _ignoreFilter(ChatFilterOption _) {}
