import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/modern_ui.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const previewDirectory = String.fromEnvironment('NAVO_UI_PREVIEW_DIR');

class _PreviewPage extends StatelessWidget {
  const _PreviewPage();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        NavoPageHeader(
          height: 56,
          title: const Text('Settings'),
          subtitle: const Text('Make Navo your own'),
          leading: NavoGlassIconButton(
            icon: const AppIcon(HeroAppIcons.chevronLeft),
            onPressed: () {},
          ),
          trailing: NavoGlassIconButton(
            icon: const AppIcon(HeroAppIcons.ellipsis),
            onPressed: () {},
          ),
        ),
        Expanded(
          child: NavoPageContent(
            child: ListView(
              padding: AppInsets.screen,
              children: [
                const SearchPill(placeholder: 'Search settings', filled: true),
                const SectionHeader(
                  title: 'Personalize',
                  padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
                ),
                SettingsCard.rows(
                  children: [
                    SettingsRow(
                      title: 'Appearance',
                      value: 'System',
                      leading: _icon(
                        HeroAppIcons.circleHalfStroke,
                        c.textSecondary,
                      ),
                      onTap: () {},
                    ),
                    const InsetDivider(leadingInset: 56),
                    SettingsRow(
                      title: 'Language',
                      value: 'English',
                      leading: _icon(HeroAppIcons.globe, c.action),
                      onTap: () {},
                    ),
                    const InsetDivider(leadingInset: 56),
                    SettingsRow(
                      title: 'Chat folders',
                      value: '4 folders',
                      leading: _icon(HeroAppIcons.solidFolder, c.textSecondary),
                      onTap: () {},
                    ),
                  ],
                ),
                const SectionHeader(
                  title: 'Notifications',
                  padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
                ),
                SettingsCard.rows(
                  children: [
                    SettingsSwitchRow(
                      title: 'Message notifications',
                      value: true,
                      onChanged: (_) {},
                      leading: _icon(HeroAppIcons.bell, c.textSecondary),
                    ),
                    const InsetDivider(leadingInset: 56),
                    SettingsRow(
                      title: 'Privacy and security',
                      leading: _icon(HeroAppIcons.shieldHalved, c.action),
                      onTap: () {},
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: c.action.withValues(alpha: .1),
                          borderRadius: BorderRadius.circular(
                            AppRadius.control,
                          ),
                        ),
                        child: Center(
                          child: AppIcon(
                            HeroAppIcons.cloudArrowDown,
                            color: c.action,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Everything in its place',
                              style: AppTextStyle.body(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'A calmer space for your conversations.',
                              style: AppTextStyle.footnote(
                                c.textSecondary,
                              ).copyWith(height: 1.4),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _icon(AppIconData icon, Color color) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(AppRadius.small),
    ),
    child: Center(child: AppIcon(icon, size: 18, color: color)),
  );
}

void main() {
  for (final dark in [false, true]) {
    testWidgets('render shared design ${dark ? 'dark' : 'light'}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        final loader = FontLoader('NavoPreview');
        loader.addFont(
          File(
            '/System/Library/Fonts/SFNS.ttf',
          ).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
        await loader.load();
        final manifest =
            jsonDecode(await rootBundle.loadString('FontManifest.json'))
                as List;
        for (final entry in manifest) {
          final font = FontLoader(entry['family'] as String);
          for (final asset in entry['fonts'] as List) {
            font.addFont(rootBundle.load(asset['asset'] as String));
          }
          await font.load();
        }
      });
      SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
      final prefs = await SharedPreferences.getInstance();
      final palette = dark ? AppColors.dark : AppColors.light;
      final key = GlobalKey();
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => ThemeController(prefs),
          child: MaterialApp(
            theme: navoComponentTheme(
              ThemeData(
                colorScheme: navoColorScheme(
                  palette,
                  dark ? Brightness.dark : Brightness.light,
                ),
                fontFamily: 'NavoPreview',
                extensions: [palette],
                scaffoldBackgroundColor: palette.background,
              ),
            ),
            home: RepaintBoundary(
              key: key,
              child: const Scaffold(body: SafeArea(child: _PreviewPage())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final output = Directory(previewDirectory);
        await output.create(recursive: true);
        await File(
          '${output.path}/navo-${dark ? 'dark' : 'light'}.png',
        ).writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }, skip: previewDirectory.isEmpty);
  }
}
