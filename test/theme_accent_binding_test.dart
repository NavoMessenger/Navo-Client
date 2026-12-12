import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/desktop_aux/desktop_aux_window_protocol.dart';
import 'package:navo/miniapp/mini_app_page.dart';
import 'package:navo/miniapp/mini_app_window_protocol.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/child_engine_glass.dart';

void main() {
  final original = AppTheme.brand;
  tearDown(() => AppTheme.applyBrand(original));
  const accents = [
    Color(0xFF007AFF),
    Color(0xFF9248D6),
    Color(0xFFFFD400),
    Color(0xFF15272C),
  ];
  test(
    'child launch accent round-trips and older payloads use default blue',
    () {
      const aux = DesktopAuxWindowArgs(
        kind: DesktopAuxWindowKind.media,
        accountSlot: 0,
        clientId: 1,
        generation: 1,
        localeTag: 'en',
        themeMode: 'system',
        brandColor: 0xFF9248D6,
      );
      expect(
        DesktopAuxWindowArgs.tryParse(aux.encode())!.brandColor,
        0xFF9248D6,
      );
      final oldAux = jsonDecode(aux.encode()) as Map<String, dynamic>;
      oldAux.remove('brandColor');
      expect(
        DesktopAuxWindowArgs.tryParse(jsonEncode(oldAux))!.brandColor,
        0xFF007AFF,
      );
      const mini = MiniAppWindowArgs(
        launch: MiniAppLaunchArgs(
          url: 'https://example.com',
          botUserId: 1,
          kind: MiniAppLaunchKind.urlOnly,
        ),
        brandColor: 0xFFFFD400,
      );
      expect(MiniAppWindowArgs.tryParse(mini.encode())!.brandColor, 0xFFFFD400);
      final oldMini = mini.toJson()..remove('brandColor');
      expect(
        MiniAppWindowArgs.tryParse(jsonEncode(oldMini))!.brandColor,
        0xFF007AFF,
      );
      for (final invalid in [-1, 0x100000000, 'red', null]) {
        expect(decodeThemeAccent(invalid), 0xFF007AFF);
      }
    },
  );
  test('open child appearance receives repeated accent updates', () {
    final initial = childAccent.value;
    addTearDown(() => applyChildAccent(initial));
    var changes = 0;
    void listener() => changes++;
    childAccent.addListener(listener);
    addTearDown(() => childAccent.removeListener(listener));
    applyChildAccent(0xFF9248D6);
    expect(AppTheme.brand, const Color(0xFF9248D6));
    applyChildAccent(0xFFFFD400);
    expect(AppTheme.brand, const Color(0xFFFFD400));
    expect(changes, 2);
  });
  test(
    'accent links and action content remain readable for pale and dark themes',
    () {
      for (final accent in accents) {
        AppTheme.applyBrand(accent);
        for (final base in [AppColors.light, AppColors.dark]) {
          final colors = base.withAccent(accent);
          expect(
            contrastRatio(colors.linkBlue, colors.card),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            contrastRatio(colors.linkBlue, colors.background),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            colors.selectedRow,
            accent.withValues(alpha: base.selectedRow.a),
          );
          expect(colors.background, base.background);
          expect(colors.textPrimary, base.textPrimary);
        }
        for (final fill in AppTheme.actionGradient) {
          expect(contrastRatio(Colors.white, fill), greaterThanOrEqualTo(4.5));
        }
      }
    },
  );
  testWidgets('changing accent rebuilds switch slider and selected chip', (
    tester,
  ) async {
    for (final accent in accents) {
      AppTheme.applyBrand(accent);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light.withAccent(accent)]),
          home: Scaffold(
            body: Column(
              children: [
                NavoGlassSwitch(value: true, onChanged: (_) {}),
                NavoGlassSlider(value: .5, onChanged: (_) {}),
                NavoChoiceChip(
                  label: 'Selected',
                  selected: true,
                  onSelected: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<glass.GlassSwitch>(find.byType(glass.GlassSwitch))
            .activeColor,
        accent,
      );
      expect(
        tester
            .widget<glass.GlassSlider>(find.byType(glass.GlassSlider))
            .activeColor,
        accent,
      );
      final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip));
      expect(chip.selectedColor, AppTheme.actionFill);
      expect(
        contrastRatio(chip.labelStyle!.color!, chip.selectedColor!),
        greaterThanOrEqualTo(4.5),
      );
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets('slider preserves explicit media track colors', (tester) async {
    AppTheme.applyBrand(Colors.purple);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SliderTheme(
            data: const SliderThemeData(
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white24,
            ),
            child: NavoGlassSlider(value: .5, onChanged: (_) {}),
          ),
        ),
      ),
    );
    final slider = tester.widget<glass.GlassSlider>(
      find.byType(glass.GlassSlider),
    );
    expect(slider.activeColor, Colors.white);
    expect(slider.inactiveColor, Colors.white24);
  });
}
