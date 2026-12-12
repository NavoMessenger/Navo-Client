//
//  Reproduces: after opening the left "+" panel, tapping the composer field
//  closes the panel but the caret/keyboard do not return on the first tap.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_input_bar.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('+ panel: first tap on the field restores the input connection', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final vm = ChatViewModel(chatId: 1, title: 'Chat', markReadOnOpen: true);

    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      (call) async {
        calls.add(call.method);
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        null,
      );
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>(
        create: (_) => theme,
        child: MaterialApp(
          home: Scaffold(
            body: ChatInputBar(vm: vm, onStartCall: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();

    final composerField = tester.widget<TextField>(find.byType(TextField));
    expect(composerField.textAlignVertical, TextAlignVertical.center);
    expect(
      composerField.decoration?.contentPadding,
      const EdgeInsets.symmetric(vertical: 9),
    );
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    final caret = editable.getLocalRectForCaret(const TextPosition(offset: 0));
    final caretCenter = editable.localToGlobal(caret.center).dy;
    expect(
      (caretCenter - tester.getRect(find.byType(TextField)).center.dy).abs(),
      lessThan(2),
    );

    // 先建立输入连接（模拟打开聊天时已聚焦）。
    tester
        .state<EditableTextState>(find.byType(EditableText).first)
        .requestKeyboard();
    await tester.pump();
    calls.clear();

    // 打开「+」面板。
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == HeroAppIcons.circlePlus,
      ),
    );
    await tester.pump();
    debugPrint('PROBE after open panel: $calls');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(
      field.readOnly,
      isTrue,
      reason: 'panel open should readOnly the field',
    );
    final editableElementBefore = tester.element(find.byType(EditableText));
    calls.clear();

    // 第一次点击输入框。
    await tester.tap(find.byType(TextField));
    await tester.pump();
    final fieldAfter = tester.widget<TextField>(find.byType(TextField));
    final editableElementAfter = tester.element(find.byType(EditableText));
    expect(
      fieldAfter.readOnly,
      isFalse,
      reason: 'panel must close on first tap',
    );
    expect(
      identical(editableElementBefore, editableElementAfter),
      isTrue,
      reason: 'composer body must survive the chrome structure switch',
    );
    expect(
      calls.contains('TextInput.setClient'),
      isTrue,
      reason: 'first tap must re-attach the input connection',
    );
    expect(
      calls.contains('TextInput.show'),
      isTrue,
      reason: 'first tap must show the IME',
    );
    // 卸载输入框并销毁 VM，取消草稿防抖计时器（不 pump 触发，避免测试
    // 环境 FFI 符号缺失崩溃）。
    await tester.pumpWidget(const SizedBox());
    vm.dispose();
  });
}
