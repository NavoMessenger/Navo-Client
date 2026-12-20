import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/adaptive_glass.dart';
import '../theme/app_theme.dart';
import '../theme/glass_performance_controller.dart';
import '../theme/glass_profile.dart';
import '../theme/glass_surface_style.dart';
import '../theme/glass_theme_bridge.dart';
import '../theme/glass_visual_policy.dart';
import '../theme/system_appearance.dart';
import '../theme/theme_controller.dart';

/// Production controls preview the local material before global commit.
class GlassAppearanceControl extends StatefulWidget {
  const GlassAppearanceControl({super.key, required this.theme});
  final ThemeController theme;
  @override
  State<GlassAppearanceControl> createState() => _GlassAppearanceControlState();
}

class _GlassAppearanceControlState extends State<GlassAppearanceControl>
    with WidgetsBindingObserver {
  final _sliderFocus = FocusNode();
  int? _previewTint;

  void _commit(double value) {
    widget.theme.glassTint = value.round();
    widget.theme.flushGlassTint();
    setState(() => _previewTint = null);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      if (_previewTint != null) setState(() => _previewTint = null);
      widget.theme.flushGlassTint();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.theme.flushGlassTint();
    _sliderFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.theme,
    builder: (context, _) {
      final tint = _previewTint ?? widget.theme.glassTint;
      final style = GlassPerformanceScope.apply(
        context,
        MediaQuery.highContrastOf(context)
            ? GlassStyleSnapshot.reduced(tint)
            : SystemAppearance.shared.resolve(
                GlassStyleSnapshot.forTint(
                  tint,
                ).copyWith(mode: widget.theme.glassPerformanceMode),
              ),
      );
      return GlassStylePreview(
        style: style,
        child: glass.LiquidGlassWidgets.wrap(
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: buildGlassThemeData(
            style,
            reduceMotion: AppMotion.reduced(context),
          ),
          child: Builder(
            builder: (context) => Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.sheet),
                    child: SizedBox(
                      height: 200,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.asset(
                            'assets/appearance/glass_landscape.png',
                            fit: BoxFit.cover,
                          ),
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    NavoGlassControlGroup(
                                      children: [
                                        NavoGlassIconButton(
                                          icon: const Icon(Icons.ios_share),
                                          semanticLabel: AppStrings.t(
                                            AppStringKeys
                                                .peerProfileActionShare,
                                          ),
                                          onPressed: () {},
                                        ),
                                        NavoGlassIconButton(
                                          icon: const Icon(NavoGlyph.ellipsis),
                                          semanticLabel: AppStrings.t(
                                            AppStringKeys.miniAppMore,
                                          ),
                                          onPressed: () {},
                                        ),
                                      ],
                                    ),
                                    const SizedBox(width: 8),
                                    NavoGlassIconButton(
                                      icon: const Icon(NavoGlyph.copy),
                                      semanticLabel: AppStrings.t(
                                        AppStringKeys.messageActionCopy,
                                      ),
                                      onPressed: () {},
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: AbsorbPointer(
                                        child: NavoGlassSearchBar(
                                          placeholder: AppStrings.t(
                                            AppStringKeys.composerPickerSearch,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const Spacer(),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    AppStrings.t('appearanceGlassPreview'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: AppTextSize.sectionTitle,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    label: AppStrings.t('appearanceGlassEffectControl'),
                    child: NavoGlassSlider(
                      key: const ValueKey('glass-tint-slider'),
                      value: tint.toDouble(),
                      max: 100,
                      divisions: 100,
                      focusNode: _sliderFocus,
                      label: '$tint%',
                      thumbColor: glassFieldFill(context),
                      onChanged: (value) =>
                          setState(() => _previewTint = value.round()),
                      onChangeEnd: _commit,
                      onChangeCancel: () => setState(() => _previewTint = null),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        AppStrings.t('appearanceGlassClear'),
                        style: AppTextStyle.footnote(
                          context.colors.textSecondary,
                        ),
                      ),
                      Text(
                        AppStrings.t('appearanceGlassTinted'),
                        style: AppTextStyle.footnote(
                          context.colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    AppStrings.t('appearanceGlassTintHelp'),
                    style: AppTextStyle.footnote(context.colors.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// A compact navigation row keeps performance policy separate from the visual
/// preview. Selection is explicit in the shared overlay, never on page entry.
class GlassPerformanceControl extends StatefulWidget {
  const GlassPerformanceControl({super.key, required this.theme});
  final ThemeController theme;
  @override
  State<GlassPerformanceControl> createState() =>
      _GlassPerformanceControlState();
}

class _GlassPerformanceControlState extends State<GlassPerformanceControl> {
  bool _open = false;
  Future<void> _choose() async {
    if (_open) return;
    _open = true;
    try {
      final choice = await showGlassSheet<GlassPerformanceMode>(
        context: context,
        builder: (context) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    AppStrings.t('appearanceGlassPerformance'),
                    style: AppTextStyle.bodyLarge(
                      context.colors.textPrimary,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    AppStrings.t('appearanceGlassPerformanceHelp'),
                    style: AppTextStyle.footnote(context.colors.textSecondary),
                  ),
                ),
                const SizedBox(height: 16),
                for (final mode in GlassPerformanceMode.values)
                  Semantics(
                    selected: widget.theme.glassPerformanceMode == mode,
                    child: NavoGlassListTile(
                      key: ValueKey('glass-performance-${mode.name}'),
                      leading: _GlassModeSample(mode: mode),
                      title: Text(
                        AppStrings.t('appearanceGlassPerformance_${mode.name}'),
                        style: DefaultTextStyle.of(context).style.merge(
                          AppTextStyle.body(context.colors.textPrimary),
                        ),
                      ),
                      subtitle: Text(
                        AppStrings.t(
                          'appearanceGlassPerformance_${mode.name}Description',
                        ),
                        style: DefaultTextStyle.of(context).style.merge(
                          AppTextStyle.footnote(context.colors.textSecondary),
                        ),
                      ),
                      trailing: widget.theme.glassPerformanceMode == mode
                          ? AppIcon(
                              HeroAppIcons.check,
                              size: AppIconSize.xl,
                              color: context.colors.action,
                            )
                          : const SizedBox(width: AppIconSize.xl),
                      onTap: () => Navigator.pop(context, mode),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      if (choice != null && mounted) widget.theme.glassPerformanceMode = choice;
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.theme,
    builder: (context, _) => NavigationRow(
      key: const ValueKey('glass-performance-settings-row'),
      onTap: _choose,
      leading: AppIcon(
        HeroAppIcons.sliders,
        size: AppIconSize.xl,
        color: context.colors.action,
      ),
      title: Text(
        AppStrings.t('appearanceGlassPerformance'),
        style: AppTextStyle.bodyLarge(context.colors.textPrimary),
      ),
      trailing: Text(
        AppStrings.t(
          'appearanceGlassPerformance_${widget.theme.glassPerformanceMode.name}',
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.body(context.colors.textTertiary),
      ),
    ),
  );
}

/// A local paint sample for each option, without starting three live renderers.
class _GlassModeSample extends StatelessWidget {
  const _GlassModeSample({required this.mode});
  final GlassPerformanceMode mode;

  @override
  Widget build(BuildContext context) {
    final style = glassStyleOf(context).copyWith(mode: mode);
    final accent = AppTheme.brand;
    final fill = compositeSurfaceColor(
      GlassVisualPolicy.selection(style, accent),
      context.colors.card,
    );
    final sheen = GlassVisualPolicy.sheen(style, GlassSemantic.control);
    return Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        gradient: sheen,
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: style.isReduced || mode == GlassPerformanceMode.powerSave
            ? null
            : Border.all(
                color: accent.withValues(
                  alpha: GlassVisualPolicy.vivid(style) ? .4 : .14,
                ),
              ),
      ),
      child: AppIcon(
        switch (mode) {
          GlassPerformanceMode.auto => HeroAppIcons.sliders,
          GlassPerformanceMode.effects => HeroAppIcons.wandMagicSparkles,
          GlassPerformanceMode.powerSave => HeroAppIcons.flash,
        },
        size: AppIconSize.xl,
        color: GlassVisualPolicy.selectionForeground(accent, fill, sheen),
      ),
    );
  }
}
