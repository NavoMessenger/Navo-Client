import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/app/bottom_tab_destinations.dart';
import 'package:navo/chat/chat_workspace.dart';
import 'package:navo/chat/composer_enter_handling.dart';
import 'package:navo/chat/selected_video_preview.dart';
import 'package:navo/chat/swipe_reply.dart';
import 'package:navo/chat/voice_message_content.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'core shortcuts win over duplicates, wide order survives restart',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final model = ThemeController(prefs);
      model.bottomShortcuts = [BottomTabIds.channels, BottomTabIds.saved];
      model.wideShortcuts = [
        'unknown',
        'messages',
        'channels',
        'settings',
        'contacts',
        'settings',
      ];
      expect(model.wideShortcuts, ['settings', 'contacts']);
      final restored = ThemeController(prefs);
      expect(restored.bottomShortcuts, ['channels', 'saved']);
      expect(restored.wideShortcuts, ['settings', 'contacts']);
      restored.bottomShortcuts = ['contacts'];
      expect(restored.wideShortcuts, ['channels', 'settings']);
      restored.resetBottomShortcuts();
      expect(restored.bottomShortcuts, BottomTabIds.defaultShortcuts);
    },
  );

  testWidgets(
    'resize uses constraints, preserves composing range and search result',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 720);
      addTearDown(tester.view.reset);
      final size = ValueNotifier<double>(1080);
      int? selected;
      final editor = TextEditingController();
      addTearDown(editor.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<double>(
              valueListenable: size,
              builder: (_, width, child) =>
                  SizedBox(width: width, child: child),
              child: AppChromeLayoutScope(
                split: true,
                inspector: true,
                child: ChatWorkspace(
                  child: Builder(
                    builder: (context) => Column(
                      children: [
                        TextField(controller: editor),
                        TextButton(
                          onPressed: () async {
                            selected = await ChatWorkspace.show(
                              context,
                              ChatPanel.search,
                              (close) => TextButton(
                                onPressed: () => close(123),
                                child: const Text('result'),
                              ),
                            );
                          },
                          child: const Text('inspect'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final input = find.byType(TextField);
      final state = tester.state(input);
      await tester.tap(find.text('inspect'));
      await tester.pumpAndSettle();
      expect(tester.getSize(input).width, inInclusiveRange(480, 746));
      final handle = find.byWidgetPredicate(
        (w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeColumn,
      );
      final start = tester.getSize(input).width;
      final canceled = await tester.startGesture(tester.getCenter(handle));
      await canceled.moveBy(const Offset(-30, 0));
      await canceled.moveBy(const Offset(-40, 0));
      await tester.pump();
      expect(tester.getSize(input).width, lessThan(start));
      await canceled.cancel();
      await tester.pumpAndSettle();
      expect(tester.getSize(input).width, start);
      await tester.drag(handle, const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(tester.getSize(input).width, lessThan(start));
      await tester.tap(input);
      const value = TextEditingValue(
        text: '周六骑行',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 2, end: 4),
      );
      tester.testTextInput.updateEditingValue(value);
      await tester.pump();
      for (final w in [540.0, 350.0, 1080.0]) {
        size.value = w;
        await tester.pumpAndSettle();
        expect(tester.state(input), same(state));
        expect(editor.value, value);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        expect(find.text('result'), w > 800 ? findsOneWidget : findsNothing);
      }
      await tester.tap(find.text('result'));
      await tester.pumpAndSettle();
      expect(selected, 123);
      expect(tester.getSize(input).width, 1080);
      await tester.tap(find.text('inspect'));
      await tester.pumpAndSettle();
      size.value = 480;
      await tester.pumpAndSettle();
      expect(input, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(input, findsOneWidget);
      expect(selected, isNull);
      await tester.tap(find.text('inspect'));
      await tester.pumpAndSettle();
      expect(find.text('result'), findsNothing);
      size.value = 960;
      await tester.pump();
      await tester.tap(find.text('inspect'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel and mouse drags never reply, touch replies once', (
    tester,
  ) async {
    var replies = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SwipeReply(
            onReply: () => replies++,
            child: const ColoredBox(
              color: Colors.blue,
              child: SizedBox(width: 300, height: 90),
            ),
          ),
        ),
      ),
    );
    final target = find.byType(SwipeReply);
    final gesture = await tester.startGesture(tester.getCenter(target));
    await gesture.moveBy(const Offset(-35, 0));
    await gesture.moveBy(const Offset(-80, 0));
    await gesture.cancel();
    expect(replies, 0);
    await tester.pumpAndSettle();
    await tester.drag(
      target,
      const Offset(-130, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(replies, 0);
    await tester.drag(target, const Offset(-130, 0));
    await tester.pumpAndSettle();
    expect(replies, 1);
  });

  testWidgets('failed media preview returns to the edited caption', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                const TextField(),
                TextButton(
                  onPressed: () =>
                      openSelectedVideoPreview(context, () async => null),
                  child: const Text('preview'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'caption');
    await tester.tap(find.text('preview'));
    await tester.pumpAndSettle();
    expect(find.text('caption'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('caption'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'caption edited');
    expect(find.text('caption edited'), findsOneWidget);
  });

  testWidgets(
    'protected workspace removes the panel and invalidates stale close callbacks',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1040, 600);
      addTearDown(tester.view.reset);
      late void Function([int?]) close;
      Widget host(int account, bool protected) => MaterialApp(
        home: Scaffold(
          body: AppChromeLayoutScope(
            split: true,
            inspector: true,
            child: ChatWorkspace(
              key: ValueKey(account),
              protected: protected,
              child: const Text('content'),
            ),
          ),
        ),
      );
      await tester.pumpWidget(host(1, false));
      final pending = ChatWorkspace.show(
        tester.element(find.text('content')),
        ChatPanel.info,
        (callback) {
          close = callback;
          return const Text('private');
        },
      );
      await tester.pumpAndSettle();
      expect(find.text('private'), findsOneWidget);
      await tester.pumpWidget(host(1, true));
      expect(find.text('private', skipOffstage: false), findsNothing);
      expect(await pending, isNull);
      await tester.pumpWidget(host(2, false));
      final replacement = ChatWorkspace.show(
        tester.element(find.text('content')),
        ChatPanel.profile,
        (_) => const Text('new'),
      );
      await tester.pumpAndSettle();
      close(88);
      await tester.pumpAndSettle();
      expect(find.text('new'), findsOneWidget);
      await tester.pumpWidget(host(3, false));
      await tester.pumpAndSettle();
      expect(find.text('new', skipOffstage: false), findsNothing);
      expect(await replacement, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'safe area, large type and minimum pane widths constrain the inspector',
    () {
      const normal = AppChromeLayout(1280);
      expect(normal.supportsInspector, isTrue);
      expect(normal.inspectorSidebarBudget, greaterThanOrEqualTo(320));
      expect(
        const AppChromeLayout(
          1280,
          safeInsets: EdgeInsets.only(right: 4),
        ).supportsInspector,
        isFalse,
      );
      expect(
        const AppChromeLayout(1280, textScale: 2).inspectorSidebarBudget,
        lessThan(320),
      );
      expect(const AppChromeLayout(900).showWideRail, isFalse);
      expect(const AppChromeLayout(980).showWideRail, isTrue);
    },
  );

  test('holding a send shortcut cannot submit a second message', () {
    final send = composerEnterShortcuts(
      false,
    ).entries.where((item) => item.value is SendComposerIntent);
    expect(send, hasLength(2));
    for (final item in send) {
      expect((item.key as SingleActivator).includeRepeats, isFalse);
    }
  });

  testWidgets('mouse selects text on a touch-enabled reply surface', (
    tester,
  ) async {
    TextSelection? selection;
    var replies = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SwipeReply(
              onReply: () => replies++,
              child: SelectableText(
                'Saturday morning ride',
                onSelectionChanged: (value, cause) => selection = value,
              ),
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byType(SelectableText));
    await tester.dragFrom(
      Offset(rect.right - 5, rect.center.dy),
      const Offset(-105, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(selection?.isCollapsed, isFalse);
    expect(replies, 0);
  });

  testWidgets('disabled reply leaves touch taps available', (tester) async {
    int taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SwipeReply(
              onReply: null,
              child: GestureDetector(
                onTap: () => taps++,
                child: const SizedBox(
                  width: 250,
                  height: 80,
                  child: ColoredBox(color: Colors.blue),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final target = find.byType(SwipeReply);
    await tester.drag(target, const Offset(-120, 0));
    await tester.tap(target);
    expect(taps, 1);
    expect(find.byIcon(Icons.reply), findsNothing);
  });

  testWidgets('waveform seek wins over swipe reply and vertical cancellation', (
    tester,
  ) async {
    var replies = 0;
    double? seek;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: SwipeReply(
                preferChildDrag: true,
                onReply: () => replies++,
                child: VoiceWaveform(
                  samples: const [1, 5, 8],
                  fraction: .5,
                  active: Colors.blue,
                  inactive: Colors.grey,
                  onSeek: (value) => seek = value,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final target = find.byType(VoiceWaveform);
    await tester.drag(target, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(replies, 0);
    expect(seek, lessThan(.5));
    seek = null;
    await tester.drag(target, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(seek, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(seek, closeTo(.55, .001));
  });
}
