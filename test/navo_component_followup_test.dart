import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/call/call_action_control.dart';
import 'package:navo/chat/composer_media_picker.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/modern_ui.dart';
import 'package:navo/components/navo_feedback.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/pill_input_field.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';

void main() {
  for (final brightness in Brightness.values) {
    test('form, menu and status roles on $brightness', () {
      final theme = navoWindowTheme(brightness);
      final c = theme.extension<AppColors>()!;
      final decoration = theme.inputDecorationTheme;
      expect(
        (decoration.border! as OutlineInputBorder).borderRadius,
        BorderRadius.circular(AppRadius.control),
      );
      final border = decoration.activeIndicatorBorder! as WidgetStateBorderSide;
      final focus = border.resolve({WidgetState.focused})!;
      expect(focus.color, c.action);
      expect(focus.width, AppMetric.focusRingWidth);
      expect(
        border.resolve({WidgetState.error, WidgetState.focused})!.color,
        c.danger,
      );
      expect(decoration.fillColor, c.searchFill);
      const checked = {WidgetState.selected};
      expect(theme.checkboxTheme.fillColor!.resolve(checked), c.action);
      expect(theme.checkboxTheme.checkColor!.resolve(checked), c.onAction);
      expect(theme.radioTheme.fillColor!.resolve(checked), c.action);
      expect(
        theme.checkboxTheme.fillColor!.resolve({
          WidgetState.disabled,
          ...checked,
        }),
        isNull,
      );
      expect(theme.popupMenuTheme.color, c.panelBackground);
      expect(theme.snackBarTheme.backgroundColor, c.textPrimary);
      for (final accent in [
        AppTheme.defaultAccent,
        Colors.black,
        Colors.white,
        const Color(0xffffe459),
        const Color(0xff8238ea),
      ]) {
        final palette = c.withAccent(accent);
        for (final surface in [palette.searchFill, palette.selectionFill]) {
          expect(
            contrastRatio(palette.action, surface),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    });
  }

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      '$platform keeps the password editor and inline search state across themes',
      (tester) async {
        final password = TextEditingController();
        final node = FocusNode();
        final query = TextEditingController();
        final submissions = <String>[];
        addTearDown(password.dispose);
        addTearDown(node.dispose);
        addTearDown(query.dispose);
        for (final brightness in [Brightness.light, Brightness.dark]) {
          await tester.pumpWidget(
            MaterialApp(
              themeAnimationDuration: Duration.zero,
              theme: navoWindowTheme(brightness).copyWith(platform: platform),
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.5),
                    highContrast: true,
                  ),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: SizedBox(
                      width: 320,
                      child: ListView(
                        children: [
                          PillInputField(
                            systemImage: NavoGlyph.lock,
                            controller: password,
                            focusNode: node,
                            placeholder: 'Password',
                            secure: true,
                          ),
                          NavoSearchField(
                            placeholder: 'Search members',
                            controller: query,
                            onSubmitted: submissions.add,
                          ),
                          const TextField(
                            decoration: InputDecoration(
                              labelText: 'Name',
                              filled: true,
                              errorText: 'Check the name',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final fields = find.byType(TextField);
          if (brightness == Brightness.light) {
            await tester.enterText(fields.first, 'draft');
            await tester.pump();
          }
          expect(node.hasFocus, isTrue);
          expect(password.text, 'draft');
          expect(tester.widget<TextField>(fields.first).obscureText, isTrue);
          final editors = tester
              .widgetList<InputDecorator>(find.byType(InputDecorator))
              .toList();
          expect(editors[0].decoration.border, InputBorder.none);
          expect(editors[1].decoration.border, InputBorder.none);
          expect(editors[2].decoration.border, isA<OutlineInputBorder>());
          expect(find.text('Check the name'), findsOneWidget);
          final context = tester.element(fields.first);
          expect(NavoGlyph.next(context), HeroAppIcons.chevronLeft.data);
          expect(NavoGlyph.back(context), HeroAppIcons.chevronRight.data);
          expect(tester.takeException(), isNull);
        }
        await tester.enterText(
          find.byType(TextField).at(1),
          't.me/sample @name',
        );
        expect(submissions, isEmpty);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expect(submissions, ['t.me/sample @name']);
        await tester.tap(find.byIcon(HeroAppIcons.circleXmark.data));
        await tester.pump();
        expect(query.text, isEmpty);
        expect(submissions, hasLength(1));
      },
    );
  }

  testWidgets(
    'call busy ink contrasts with active and destructive controls even on video',
    (tester) async {
      int taps = 0;
      for (final reduced in [false, true]) {
        final theme = navoWindowTheme(Brightness.dark);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  highContrast: reduced,
                  disableAnimations: reduced,
                ),
                child: Row(
                  children: [
                    for (final danger in [false, true])
                      CallActionControl(
                        icon: NavoGlyph.users,
                        label: danger ? 'End' : 'Members',
                        onPressed: () => taps++,
                        active: true,
                        busy: true,
                        danger: danger,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final controls = tester
            .widgetList<NavoGlassIconButton>(find.byType(NavoGlassIconButton))
            .toList();
        expect(controls.map((w) => w.tint), [
          theme.colorScheme.primary,
          AppTheme.dangerFill,
        ]);
        for (final control in controls) {
          final ink = (control.icon as NavoBusyIndicator).foreground!;
          expect(contrastRatio(ink, control.tint!), greaterThanOrEqualTo(4.5));
          expect(control.onPressed, isNull);
        }
        if (!reduced) {
          final rendered = tester.widgetList<glass.GlassIconButton>(
            find.byType(glass.GlassIconButton),
          );
          expect(
            rendered.map((w) => w.settings!.glassColor),
            controls.map((w) => w.tint),
          );
        } else {
          expect(find.byType(CircularProgressIndicator), findsNothing);
          final fallback = tester.widgetList<IconButton>(
            find.byType(IconButton),
          );
          expect(
            fallback.map(
              (w) => w.style!.backgroundColor!.resolve({WidgetState.disabled}),
            ),
            controls.map((w) => w.tint),
          );
        }
        await tester.tap(find.byType(NavoBusyIndicator).first);
        expect(taps, 0);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'compact composer search stays within the keyboard at large text',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: navoWindowTheme(Brightness.light),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: SizedBox(
                width: 320,
                child: ComposerMediaPicker(
                  height: 150,
                  chatId: 1,
                  onInsertEmoji: (_) {},
                  onInsertCustomEmoji: (_, _) {},
                  onSendSticker: (_) {},
                  onSendGif: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(NavoSearchField), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField), 'abc');
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('retry stays reachable in a short large-text pane', (
    tester,
  ) async {
    int retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: navoWindowTheme(Brightness.light),
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: SizedBox(
              height: 154,
              width: 320,
              child: EmptyState(
                title: AppStringKeys.groupManagementLoadFailed,
                icon: HeroAppIcons.triangleExclamation,
                compact: true,
                actionLabel: AppStringKeys.summaryRetry,
                onAction: () => retries++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final retry = find.byType(PrimaryButton);
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retries, 1);
    expect(tester.takeException(), isNull);
  });
}
