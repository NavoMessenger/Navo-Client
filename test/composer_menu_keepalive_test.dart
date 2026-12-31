//
//  composer_menu_keepalive_test.dart
//
//  Reproduces the app's global keyboard-dismiss listener (_KeyboardDismissOnTap
//  in main.dart): any pointer-down with a focused text field unfocuses unless
//  the tap lands inside a SoftKeyboardKeepAlive subtree. The context menu lives
//  in the root overlay, so menu taps must be exempt via the keep-alive marker;
//  otherwise the keyboard collapses and every menu button dies.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_format_menu.dart';
import 'package:navo/chat/emoji_text_controller.dart';
import 'package:navo/components/desktop.dart';

void main() {
  testWidgets(
    'AI selection overlay survives pointer down until iOS paste fires',
    (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      // Match Navo's outer listener. The overlay is above the route, so a
      // listener inside MaterialApp.home cannot reproduce this failure.
      await tester.pumpWidget(
        Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) {
            if (focus.hasFocus &&
                !isSoftKeyboardKeepAliveHit(e.position, viewId: e.viewId)) {
              focus.unfocus();
            }
          },
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: TextField(
                  controller: controller,
                  focusNode: focus,
                  contextMenuBuilder: (context, state) =>
                      AdaptiveTextSelectionToolbar.buttonItems(
                        anchors: state.contextMenuAnchors,
                        buttonItems: [
                          ContextMenuButtonItem(
                            label: 'Paste',
                            onPressed: () {
                              state.hideToolbar();
                              controller.text = '普通中文';
                            },
                          ),
                        ],
                      ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      final state = tester.state<EditableTextState>(find.byType(EditableText));
      state.showToolbar();
      await tester.pumpAndSettle();
      final tap = await tester.startGesture(
        tester.getCenter(find.text('Paste')),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(focus.hasFocus, isTrue);
      await tap.up();
      await tester.pumpAndSettle();
      expect(controller.text, '普通中文');
      await tester.tapAt(const Offset(8, 80));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('menu taps survive the app keyboard-dismiss listener', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.hasStrings') {
          return <String, dynamic>{'value': true};
        }
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': 'pasted-from-clipboard'};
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
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            final focus = FocusManager.instance.primaryFocus;
            if (focus == null || !focus.hasFocus) return;
            if (isSoftKeyboardKeepAliveHit(
              event.position,
              viewId: event.viewId,
            )) {
              return;
            }
            final renderObject = focus.context?.findRenderObject();
            if (renderObject is RenderBox && renderObject.attached) {
              final topLeft = renderObject.localToGlobal(Offset.zero);
              final bottomRight = renderObject.localToGlobal(
                Offset(renderObject.size.width, renderObject.size.height),
              );
              if (Rect.fromPoints(
                topLeft,
                bottomRight,
              ).contains(event.position)) {
                return;
              }
            }
            focus.unfocus();
          },
          child: Scaffold(
            body: Center(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                contextMenuBuilder: (context, editableTextState) =>
                    mobileComposerContextMenu(editableTextState),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(TextField));
    await tester.pumpAndSettle();

    expect(find.text('Paste'), findsOneWidget);
    expect(focusNode.hasFocus, isTrue, reason: '菜单弹出后输入框应保持焦点（键盘不消失）');

    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();

    expect(controller.text, 'pasted-from-clipboard');
  });
}
