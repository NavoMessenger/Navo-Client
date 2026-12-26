import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chat/chat_auto_delete_settings.dart';
import 'package:navo/chat/chat_input_bar.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/composer_media_picker.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_visual_policy.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ComposerViewModel extends ChatViewModel {
  _ComposerViewModel() : super(chatId: 1, title: 'Chat', markReadOnOpen: false);

  // This material test has no TDLib transport.
  @override
  void sendTyping() {}

  @override
  void setDraft(
    String value, {
    String? formattedText,
    List<Map<String, dynamic>> entities = const [],
  }) {
    draft = value;
  }

  final autoDeleteChanges = <int>[];

  @override
  Future<void> setMessageAutoDeleteTime(int seconds) async {
    autoDeleteChanges.add(seconds);
    messageAutoDeleteTime = seconds;
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'composer timer opens at the current value, applies and turns off without losing draft',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final vm = _ComposerViewModel()
        ..canSendMessages = true
        ..meId = 10
        ..peerUserId = 11
        ..messageAutoDeleteTime = const Duration(days: 7).inSeconds;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  child: ChatInputBar(vm: vm, onStartCall: (_) {}),
                ),
              ),
            ),
          ),
        ),
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration?.hintText, 'Message…');
      final timer = find.byType(ChatAutoDeleteIndicator);
      expect(
        find.descendant(of: timer, matching: find.text('1 week')),
        findsOneWidget,
      );
      field.focusNode!.requestFocus();
      await tester.pump();
      expect(timer, findsNothing);

      await tester.enterText(find.byType(TextField), 'draft');
      field.focusNode!.unfocus();
      await tester.pump();
      expect(timer, findsNothing);

      field.controller!.text = ' ';
      await tester.pump();
      expect(timer, findsNothing);

      field.controller!.clear();
      await tester.pump();
      expect(timer, findsOneWidget);

      await tester.tap(timer);
      await tester.pumpAndSettle();
      field.controller!.text = 'draft';
      await tester.pump();
      final picker = tester.widget<CupertinoPicker>(
        find.byType(CupertinoPicker),
      );
      expect(picker.scrollController!.selectedItem, 6);
      picker.scrollController!.jumpToItem(7);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set auto-delete'));
      await tester.pumpAndSettle();
      expect(vm.autoDeleteChanges, [const Duration(days: 14).inSeconds]);
      expect(timer, findsNothing);
      expect(field.controller!.text, 'draft');
      field.controller!.clear();
      await tester.pump();
      expect(
        tester.widget<ChatAutoDeleteIndicator>(timer).seconds,
        const Duration(days: 14).inSeconds,
      );
      await tester.tap(timer);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off auto-delete'));
      await tester.pumpAndSettle();
      expect(vm.autoDeleteChanges.last, 0);
      expect(timer, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      theme.dispose();
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'floating media picker uses one opaque surface through focus: $brightness',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        final vm = _ComposerViewModel()..canSendMessages = true;
        theme.glassTint = 0;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(
                brightness: brightness,
                extensions: [
                  brightness == Brightness.light
                      ? AppColors.light
                      : AppColors.dark,
                ],
              ),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ChatInputBar(vm: vm, onStartCall: (_) {}),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final composer = tester.widget<TextField>(find.byType(TextField));
        composer.controller!.text = 'draft survives picker focus';
        await tester.pump();
        await tester.tap(
          find.byWidgetPredicate(
            (widget) =>
                widget is AppIcon && widget.icon == HeroAppIcons.solidFaceSmile,
          ),
        );
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final picker = find.byType(ComposerMediaPicker);
        expect(picker, findsOneWidget);
        final readingSurface = find
            .descendant(of: picker, matching: find.byType(Material))
            .first;
        final panel = tester.widget<Material>(readingSurface);
        expect(panel.borderRadius, BorderRadius.circular(AppRadius.sheet));
        expect(panel.clipBehavior, Clip.antiAlias);
        final readingColor = panel.color!;
        expect(readingColor.a, 1);
        final glassShell = find.ancestor(
          of: picker,
          matching: find.byType(glass.AdaptiveLiquidGlassLayer),
        );
        expect(glassShell, findsNothing);
        final search = find.descendant(
          of: picker,
          matching: find.byType(TextField),
        );
        await tester.tap(search);
        await tester.pump(const Duration(milliseconds: 100));
        expect(glassShell, findsNothing);
        expect(tester.widget<Material>(readingSurface).color, readingColor);
        expect(composer.controller!.text, 'draft survives picker focus');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        vm.dispose();
        theme.flushGlassTint();
        theme.dispose();
      },
    );

    testWidgets(
      'composer follows glass density without losing draft: $brightness',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        final vm = _ComposerViewModel()..canSendMessages = true;
        theme.glassTint = 0;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(
                brightness: brightness,
                extensions: [
                  brightness == Brightness.light
                      ? AppColors.light
                      : AppColors.dark,
                ],
                // Even a filled app-wide input theme must not cover the glass.
                inputDecorationTheme: const InputDecorationTheme(filled: true),
              ),
              home: Scaffold(
                body: ChatInputBar(vm: vm, onStartCall: (_) {}),
              ),
            ),
          ),
        );
        await tester.pump();
        final field = find.byType(TextField);
        final editableState = tester.state(find.byType(EditableText));
        tester.widget<TextField>(field).controller!.text = 'draft survives';
        for (final tint in [0, 50, 100]) {
          theme.glassTint = tint;
          await tester.pump();
          final shell = tester.widget<glass.GlassContainer>(
            find
                .ancestor(
                  of: field,
                  matching: find.byType(glass.GlassContainer),
                )
                .first,
          );
          // A shared shell inherits the exact same material from its owner.
          final settings =
              shell.settings ??
              tester
                  .widget<glass.AdaptiveLiquidGlassLayer>(
                    find
                        .ancestor(
                          of: field,
                          matching: find.byType(glass.AdaptiveLiquidGlassLayer),
                        )
                        .first,
                  )
                  .settings!;
          expect(
            settings.glassColor.a,
            closeTo(
              GlassVisualPolicy.fillAlpha(
                theme.glassStyle,
                brightness,
                GlassSurfaceRole.control,
              ),
              .005,
            ),
          );
          expect(settings.glassColor.a, lessThanOrEqualTo(1));
          expect(settings.saturation, theme.glassStyle.saturation);
          expect(tester.widget<TextField>(field).decoration!.filled, isFalse);
          expect(
            tester.widget<TextField>(field).controller!.text,
            'draft survives',
          );
          expect(tester.state(find.byType(EditableText)), same(editableState));
        }
        await tester.pumpWidget(const SizedBox());
        vm.dispose();
        theme.dispose();
      },
    );
  }
}
