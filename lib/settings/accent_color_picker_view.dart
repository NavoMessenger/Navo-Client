//
//  accent_color_picker_view.dart
//
//  A full-page custom swatch picker for a Telegram accent color (the name
//  color via setAccentColor, or the profile color via setProfileAccentColor).
//  Returns the chosen id via Navigator.pop (or -1 for “none” when allowed).
//  No Material dialog — flat NavHeader + 保存.
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/ui_components.dart';
import '../premium/accent_colors_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';

/// The 7 built-in Telegram peer/name accent colors (ids 0–6, light theme).
/// Higher ids come from [AccentColorsStore] via updateAccentColors.
const List<Color> kAccentColors = [
  Color(0xFFCC5049), // 0 red
  Color(0xFFD67722), // 1 orange
  Color(0xFF955CDB), // 2 purple
  Color(0xFF40A920), // 3 green
  Color(0xFF309EBA), // 4 cyan
  Color(0xFF368AD1), // 5 blue
  Color(0xFFC7508B), // 6 pink
];

class AccentColorPickerView extends StatefulWidget {
  const AccentColorPickerView({
    super.key,
    required this.title,
    required this.selectedId,
    this.allowNone = false,
    this.footnote,
  });

  final String title;
  final int selectedId;
  final bool allowNone; // profile color may be cleared (id -1)
  final String? footnote;

  @override
  State<AccentColorPickerView> createState() => _AccentColorPickerViewState();
}

class _AccentColorPickerViewState extends State<AccentColorPickerView> {
  late int _sel = widget.selectedId;

  @override
  void initState() {
    super.initState();
    AccentColorsStore.shared.ensureStarted();
  }

  List<(int, Color)> _swatches() {
    final out = <(int, Color)>[];
    for (var i = 0; i < kAccentColors.length; i++) {
      out.add((i, kAccentColors[i]));
    }
    for (final info in AccentColorsStore.shared.sorted) {
      if (info.id < 0 || info.id < kAccentColors.length) continue;
      out.add((info.id, info.primary));
    }
    // Ensure the currently selected id is visible even if not in catalog yet.
    if (_sel >= 0 && !out.any((e) => e.$1 == _sel)) {
      final known = AccentColorsStore.shared[_sel]?.primary;
      out.add((_sel, known ?? AppTheme.brand));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    context.watch<AccentColorsStore>();
    final swatches = _swatches();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: widget.title,
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(_sel),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    AppStrings.t(AppStringKeys.accentColorPickerSave),
                    style: AppTextStyle.bodyLarge(
                      AppTheme.brand,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    glassCard(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Wrap(
                          spacing: 18,
                          runSpacing: 18,
                          children: [
                            if (widget.allowNone) _swatch(-1, null),
                            for (final entry in swatches)
                              _swatch(entry.$1, entry.$2),
                          ],
                        ),
                      ),
                    ),
                    if (widget.footnote != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
                        child: Text(
                          widget.footnote!,
                          style: AppTextStyle.footnote(
                            c.textTertiary,
                          ).copyWith(height: 1.35),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _swatch(int id, Color? color) {
    final selected = _sel == id;
    return GestureDetector(
      onTap: () => setState(() => _sel = id),
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 120),
        ),
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color ?? Colors.transparent,
          border: Border.all(
            color: selected
                ? AppTheme.brand
                : (color == null
                      ? context.colors.textTertiary
                      : Colors.transparent),
            width: selected ? 3 : 1.5,
          ),
        ),
        child: selected
            ? Icon(
                NavoGlyph.check,
                color: color == null
                    ? context.colors.textPrimary
                    : readableForeground(color),
                size: 22,
              )
            : (color == null
                  ? AppIcon(
                      HeroAppIcons.ban,
                      size: 18,
                      color: context.colors.textTertiary,
                    )
                  : null),
      ),
    );
  }
}
