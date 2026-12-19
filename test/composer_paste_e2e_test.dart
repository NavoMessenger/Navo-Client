//
//  composer_paste_e2e_test.dart
//
//  End-to-end guard for the mobile composer long-press paste path: build a
//  TextField with the exact composer controller + context menu builder +
//  format toolbar, long-press to open the menu, tap Paste, and assert the
//  clipboard text lands in the controller. Runs for Android and iOS.
//

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_format_menu.dart';
import 'package:navo/chat/emoji_text_controller.dart';
import 'package:navo/components/desktop.dart';
import 'package:navo/l10n/app_localizations.dart';

void main() {
  testWidgets(
    'Android select all opens format actions and keeps keyboard focus',
    (tester) async {
      tester.view.physicalSize = const Size(390, 760);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 385);
      addTearDown(tester.view.reset);
      final controller = EmojiTextEditingController()..text = 'first second';
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: Center(
              child: TextField(
                controller: controller,
                focusNode: focus,
                contextMenuBuilder: (_, editor) =>
                    mobileComposerContextMenu(editor, controller: controller),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      controller.selection = const TextSelection.collapsed(offset: 5);
      editor.showToolbar();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(
        controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 12),
      );

      final quote = find.text(AppStrings.t(AppStringKeys.composerFormatQuote));
      expect(quote.hitTestable(), findsOneWidget);
      expect(
        isSoftKeyboardKeepAliveHit(
          tester.getCenter(quote.hitTestable()),
          viewId: tester.view.viewId,
        ),
        isTrue,
      );
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      final scroll = find.descendant(
        of: find.byType(TextSelectionToolbar),
        matching: find.byType(SingleChildScrollView),
      );
      final date = find.text(AppStrings.t(AppStringKeys.composerFormatDate));
      expect(date.hitTestable(), findsNothing);
      await tester.drag(scroll, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(date.hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(quote.hitTestable());
      await tester.pumpAndSettle();
      final (_, entities) = controller.toFormatted();
      expect(entities.single['offset'], 0);
      expect(entities.single['length'], 12);
      expect(entities.single['type'], {'@type': 'textEntityTypeBlockQuote'});
      expect(focus.hasFocus, isTrue);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('iOS offers formatting with its selection toolbar', (
    tester,
  ) async {
    final controller = EmojiTextEditingController()..text = 'first second';
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: Center(
            child: TextField(
              controller: controller,
              contextMenuBuilder: (_, editor) =>
                  mobileComposerContextMenu(editor, controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    editor.selectAll(SelectionChangedCause.toolbar);
    editor.showToolbar();
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoTextSelectionToolbar), findsOneWidget);
    final spoiler = find.text(
      AppStrings.t(AppStringKeys.composerFormatSpoiler),
    );
    await tester.tap(spoiler.hitTestable());
    await tester.pumpAndSettle();
    final (_, entities) = controller.toFormatted();
    expect(entities.single['length'], 12);
    expect(entities.single['type'], {'@type': 'textEntityTypeSpoiler'});
    expect(editor.widget.focusNode.hasFocus, isTrue);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('mobile long-press paste inserts text ($platform)', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.hasStrings') {
            return <String, dynamic>{'value': true};
          }
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{
              'text': 't.me/Example/5 @Alice https://navo.social/Example',
            };
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: TextField(
                controller: controller,
                contextMenuBuilder: (context, editableTextState) {
                  // 与聊天输入框移动端完全相同的路径。
                  return mobileComposerContextMenu(editableTextState);
                },
              ),
            ),
          ),
        ),
      );

      // Focus the field, then long-press to open the context menu.
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(TextField));
      await tester.pumpAndSettle();

      expect(find.text('Paste'), findsOneWidget);

      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();

      expect(
        controller.text,
        't.me/Example/5 @Alice https://navo.social/Example',
      );
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
