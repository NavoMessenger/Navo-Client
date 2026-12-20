import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/summary/summary_share_palette.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final original = AppTheme.brand;
  tearDown(() => AppTheme.applyBrand(original));

  for (final brightness in Brightness.values) {
    final base = brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    test(
      'reading, action, status and bubble pairs meet contrast in ${brightness.name}',
      () {
        for (final accent in [
          AppTheme.defaultAccent,
          const Color(0xff007aff),
          Colors.white,
          Colors.black,
          const Color(0xffffee88),
          const Color(0xff562489),
        ]) {
          final c = base.withAccent(accent);
          void check(Color ink, Color surface) => expect(
            contrastRatio(ink, surface),
            greaterThanOrEqualTo(4.5),
            reason: '$brightness, $accent, $ink on $surface',
          );
          for (final surface in [c.background, c.card]) {
            for (final ink in [
              c.textPrimary,
              c.textSecondary,
              c.action,
              c.linkBlue,
              c.success,
              c.warning,
              c.danger,
            ]) {
              check(ink, surface);
            }
          }
          check(c.onAction, c.action);
          check(c.textPrimary, c.selectionFill);
          check(c.bubbleIncomingText, c.bubbleIncoming);
          final p = c.outgoingBubble;
          for (final ink in [p.primary, p.secondary, p.status, p.link]) {
            check(ink, p.fill);
            for (final backdrop in [Colors.white, Colors.black]) {
              check(ink, Color.alphaBlend(p.glassFill, backdrop));
            }
          }
          final share = SummarySharePalette(
            brightness: brightness,
            brand: accent,
          );
          for (final background in [share.bgTop, share.bgBottom]) {
            check(
              share.secondary,
              Color.alphaBlend(share.panelFill, background),
            );
          }
        }
      },
    );
  }
  test(
    'first run and explicit legacy blue stay distinct after restore',
    () async {
      for (final saved in [null, 0xff007aff, 0xfffdfdfd, 0xff090909]) {
        SharedPreferences.setMockInitialValues({'brandColor': ?saved});
        final prefs = await SharedPreferences.getInstance();
        final controller = ThemeController(prefs);
        final expected = saved == null ? AppTheme.defaultAccent : Color(saved);
        expect(controller.brandColor, expected);
        expect(AppTheme.brand, expected);
        expect(prefs.getInt('brandColor'), saved);
        controller.dispose();
      }
    },
  );
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      '${platform.name} compact, large text and RTL retain draft and focus across themes',
      (tester) async {
        final desktop =
            platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows;
        SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
        final prefs = await SharedPreferences.getInstance();
        final controller = ThemeController(prefs);
        final search = TextEditingController();
        final focus = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(search.dispose);
        addTearDown(focus.dispose);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var actions = 0;
        for (final width in desktop ? [560, 960, 1280] : [320, 390, 430]) {
          final scale = platform == TargetPlatform.windows
              ? (width == 560 ? 1.25 : 1.5)
              : 1.0;
          tester.view.devicePixelRatio = scale;
          tester.view.physicalSize = Size(width * scale, 820 * scale);
          for (final brightness in Brightness.values) {
            final dark = brightness == Brightness.dark;
            final c = dark ? AppColors.dark : AppColors.light;
            final theme = navoComponentTheme(
              ThemeData(
                colorScheme: navoColorScheme(c, brightness),
                platform: platform,
                extensions: [c],
                scaffoldBackgroundColor: c.background,
              ),
            );
            expect(theme.colorScheme.primary, c.action);
            expect(theme.colorScheme.onPrimary, c.onAction);
            expect(theme.listTileTheme.selectedTileColor, c.selectionFill);
            await tester.pumpWidget(
              ChangeNotifierProvider.value(
                value: controller,
                child: MaterialApp(
                  theme: theme,
                  themeAnimationDuration: Duration.zero,
                  home: MediaQuery(
                    data: MediaQueryData.fromView(tester.view).copyWith(
                      textScaler: TextScaler.linear(dark ? 1.5 : 1),
                      disableAnimations: true,
                      highContrast: dark,
                    ),
                    child: Directionality(
                      textDirection: dark
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      child: Scaffold(
                        body: NavoPageContent(
                          child: ListView(
                            padding: AppInsets.screen,
                            children: [
                              NavoSearchField(
                                placeholder: 'Search',
                                controller: search,
                                focusNode: focus,
                              ),
                              SettingsCard.rows(
                                children: [
                                  SettingsRow(
                                    title:
                                        'Notification and privacy preferences',
                                    value: 'System default',
                                    onTap: () {},
                                  ),
                                  SettingsSwitchRow(
                                    title: 'Notifications',
                                    value: true,
                                    onChanged: (_) {},
                                  ),
                                ],
                              ),
                              const Align(child: UnreadBadge(count: 127)),
                              NavoGlassButton(
                                label: 'Save',
                                prominent: true,
                                onPressed: () {
                                  actions++;
                                },
                              ),
                              const NavoGlassButton(
                                label: 'Disabled',
                                onPressed: null,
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
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            if (search.text.isEmpty) {
              await tester.enterText(
                find.byType(EditableText),
                'draft @name t.me/sample',
              );
              await tester.pump();
            }
            expect(search.text, 'draft @name t.me/sample');
            expect(focus.hasFocus, isTrue);
            expect(
              tester.getSize(find.byType(NavoPageContent).first).width,
              lessThanOrEqualTo(width.toDouble()),
            );
          }
        }
        await tester.tap(find.text('Disabled'));
        await tester.pump();
        expect(actions, 0);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(actions, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }
}
