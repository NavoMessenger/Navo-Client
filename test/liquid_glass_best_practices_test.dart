import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final lib = Directory('lib');

  Iterable<File> dartSources() sync* {
    for (final entity in lib.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) yield entity;
    }
  }

  test('premium glass is confined to centralized policy', () {
    const allowed = <String>{
      'lib/theme/glass_profile.dart',
      'lib/theme/glass_performance_controller.dart',
      'lib/theme/adaptive_glass.dart',
      'lib/theme/glass_theme_bridge.dart',
      'lib/theme/glass_visual_policy.dart',
      'lib/theme/glass_surface_style.dart',
      'lib/components/overlay_frame.dart',
    };
    final offenders = <String>[];
    for (final file in dartSources()) {
      if (file.readAsStringSync().contains('GlassQuality.premium')) {
        final relative = file.path.replaceFirst(
          '${Directory.current.path}/',
          '',
        );
        if (!allowed.contains(relative)) offenders.add(relative);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Premium must be selected only by the centralized material/performance policy; '
          'lists, media and ordinary controls may not force it.',
    );
  });

  test('root setup keeps accessibility and per-window adaptive rendering', () {
    final source = File('lib/main.dart').readAsStringSync();
    final surfaces = File(
      'lib/theme/glass_surface_style.dart',
    ).readAsStringSync();
    expect(source, contains('LiquidGlassWidgets.initialize'));
    expect(source, contains('enablePerformanceMonitor: false'));
    final adaptive = File('lib/theme/adaptive_glass.dart').readAsStringSync();
    expect(source, contains('NavoAdaptiveGlass('));
    expect(source, contains('mode: glassThemeController.glassPerformanceMode'));
    expect(adaptive, contains('brightnessResolver: Theme.maybeBrightnessOf'));
    expect(adaptive, contains('GlassPerformanceController()'));
    expect(adaptive, contains('removeTimingsCallback'));
    expect(source, isNot(contains('adaptiveQuality: true')));
    expect(source, isNot(contains('buildGlassAdaptiveConfig')));
    expect(source, isNot(contains('glassAdaptiveQualityPreferenceKey')));
    expect(source, isNot(contains('glassQualityCeiling')));
    expect(surfaces, isNot(contains('GlassAdaptiveScopeData')));
    expect(surfaces, isNot(contains('MemoryBudgetController')));
    expect(
      source,
      matches(r'GlassNavigationShell\(\s*child: themedChild,?\s*\)'),
    );
  });

  test('call backdrop does not allocate a full-screen liquid-glass layer', () {
    final source = File('lib/call/call_screen.dart').readAsStringSync();
    expect(source, isNot(contains('GlassContainer(')));
    expect(source, contains('ImageFiltered('));
  });

  test('composite chrome uses the shared control-group layer', () {
    final drawer = File('lib/app/main_tab_view.dart').readAsStringSync();
    final composer = File('lib/chat/chat_input_bar.dart').readAsStringSync();
    final components = File(
      'lib/components/navo_glass_components.dart',
    ).readAsStringSync();

    expect(drawer, contains('child: glassControlGroup('));
    expect(drawer, contains('material: GlassMaterial.elevated'));
    expect(drawer, contains('semantic: GlassSemantic.overlay'));
    expect(drawer, contains('color: opaqueSurfaceColor(context)'));
    expect(drawer, contains('NavoGlassBottomBar('));
    expect(components, contains('glass.GlassTabBar.minimizable('));
    expect(components, contains('glass.GlassTabBar.bottom('));
    expect(
      'unselectedIconColor: context.colors.textSecondary'
          .allMatches(components)
          .length,
      greaterThanOrEqualTo(2),
    );
    expect(
      'unselectedLabelColor: context.colors.textSecondary'
          .allMatches(components)
          .length,
      greaterThanOrEqualTo(2),
    );
    expect(
      'adaptiveBrightness: false'.allMatches(components).length,
      greaterThanOrEqualTo(2),
    );
    expect(drawer, contains('GlassTabBarMinimizeController'));
    expect(drawer, contains('listenable: minimizeController'));
    expect(
      drawer,
      contains('enabled: widget.active && !minimizeController.minimized'),
      reason:
          'The expanded immersive edge must disappear when the mobile dock '
          'collapses to its selected icon.',
    );
    expect(
      'child: glassControlGroup('.allMatches(drawer).length,
      greaterThanOrEqualTo(1),
    );
    expect(
      composer,
      matches(r'child: glassSurface\(\s*semantic: GlassSemantic.control,'),
    );
    expect(components, contains('return glassControlGroup('));

    final surfaces = File(
      'lib/theme/glass_surface_style.dart',
    ).readAsStringSync();
    final barStart = surfaces.indexOf('Widget glassBar(');
    final floatingStart = surfaces.indexOf('Widget glassFloatingBar(');
    final bar = surfaces.substring(barStart, floatingStart);
    final floatingEnd = surfaces.indexOf('Widget glassCard(', floatingStart);
    final floating = surfaces.substring(floatingStart, floatingEnd);
    expect(bar, contains('glass.AdaptiveLiquidGlassLayer('));
    expect(bar, contains('glass.AdaptiveGlass.grouped('));
    expect(bar, isNot(contains('glass.GlassContainer(')));
    expect(floating, contains('child: glassControlGroup('));
  });

  test('shared scaffold delegates overlay z-ordering to GlassScaffold', () {
    final source = File(
      'lib/components/navo_glass_components.dart',
    ).readAsStringSync();
    final start = source.indexOf('class NavoGlassScaffold');
    final end = source.indexOf('class NavoGlassAppBar', start);
    final scaffold = source.substring(start, end);
    expect(scaffold, contains('bodyOverlays: ['));
    expect(scaffold, isNot(contains('final stackBody = Stack(')));
  });

  test('every desktop child engine initializes and wraps glass', () {
    for (final path in [
      'lib/desktop_aux/desktop_aux_window_main.dart',
      'lib/miniapp/mini_app_window_main.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, contains('await initializeChildEngineGlass()'));
      expect(source, contains('wrapChildEngineGlass('));
    }
  });

  test('desktop media chrome uses adaptive glass controls', () {
    final source = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();
    expect(source, isNot(contains('IconButton.filledTonal(')));
    expect(
      '_AuxGlassIconButton('.allMatches(source).length,
      greaterThanOrEqualTo(10),
    );
    expect(source, contains('NavoGlassIconButton.media('));
    expect(source, contains('class _AuxGlassIconButton'));
    expect(
      source,
      isNot(contains('settings: glass.LiquidGlassSettings(')),
      reason:
          'Interactive child-window controls must inherit the shared dark '
          'edge policy instead of hard-coding light/glow intensity.',
    );
    expect(
      'settings: glassSettingsFor('.allMatches(source).length,
      0,
      reason: 'Child-window controls must use the shared NavoGlass adapter.',
    );
  });

  test('Mini App has no live PlatformView capture', () {
    final source = File('lib/miniapp/mini_app_page.dart').readAsStringSync();
    expect('platformViewBackdrop: true'.allMatches(source).length, 0);
    expect(source, contains('Widget _platformViewShell('));
    expect(source, contains('c.panelBackground.withValues(alpha: 0.98)'));
  });

  test('production navigation has no direct Material AppBar', () {
    final offenders = <String>[];
    for (final file in dartSources()) {
      if (RegExp(r'\bAppBar\(').hasMatch(file.readAsStringSync())) {
        offenders.add(file.path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'Use NavoGlassAppBar / GlassAppBar for navigation chrome.',
    );
  });

  test('raw base glass surfaces stay on the deliberate allowlist', () {
    const allowed = <String>{
      'lib/components/overlay_frame.dart',
      'lib/theme/glass_surface_style.dart',
      'lib/settings/appearance_view.dart',
      'lib/summary/summary_share_card.dart',
    };
    final offenders = <String>[];
    for (final file in dartSources()) {
      final source = file.readAsStringSync();
      if (!source.contains('glass.GlassContainer(')) continue;
      final relative = file.path.replaceFirst('${Directory.current.path}/', '');
      if (!allowed.contains(relative)) offenders.add(relative);
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Route raw surfaces through shared semantic helpers unless the '
          'surface is an isolated style preview/export.',
    );
  });

  test('repeated compatibility cards render as opaque content', () {
    final source = File(
      'lib/theme/glass_surface_style.dart',
    ).readAsStringSync();
    final start = source.indexOf('Widget glassCard(');
    final end = source.indexOf('Widget glassPill(', start);
    final helper = source.substring(start, end);
    expect(helper, contains('GlassSemantic semantic = GlassSemantic.list'));
    expect(helper, contains('GlassVisualPolicy.opaque(style, semantic)'));
    expect(helper, contains('opaqueSurfaceColor(context, elevated: true)'));
  });

  test('advanced glass controls and state are fully removed', () {
    final appearance = File(
      'lib/settings/appearance_view.dart',
    ).readAsStringSync();
    final controller = File(
      'lib/theme/theme_controller.dart',
    ).readAsStringSync();
    expect(appearance, contains('GlassAppearanceControl(theme: theme)'));
    expect(appearance, isNot(contains('glassAdvancedEnabled')));
    expect(appearance, isNot(contains('_glassAdvancedSlider')));
    expect(controller, isNot(contains('set glassStrength(')));
    expect(controller, isNot(contains('set glassOpacityScale')));
    expect(controller, isNot(contains('set glassBlurScale')));
  });

  test('shared routes install navigation shell and morph-capable sheets', () {
    final routes = File('lib/app/navo_router.dart').readAsStringSync();
    final sheets = File(
      'lib/components/confirm_dialog.dart',
    ).readAsStringSync();
    expect(routes, contains('TypedStatefulShellRoute'));
    expect(sheets, contains('glass.GlassMorphAnchor? morphFrom'));
    expect(sheets, contains('glass.GlassModalSheet.show<T>('));
  });

  test('primary actions use the shared official glass button adapter', () {
    final offenders = <String>[];
    final legacyButton = RegExp(
      r'\b(?:FilledButton|ElevatedButton|OutlinedButton)(?:\.[A-Za-z]+)?\s*\(',
    );
    for (final file in dartSources()) {
      if (legacyButton.hasMatch(file.readAsStringSync())) {
        offenders.add(file.path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Primary actions must use NavoGlassButton/GlassButton. Inline '
          'TextButton links may remain ordinary content controls.',
    );
  });

  test('styles never pretend that copyWith color null restores inheritance', () {
    final offenders = <String>[];
    for (final file in dartSources()) {
      if (RegExp(
        r'copyWith\s*\(\s*color\s*:\s*null\s*\)',
      ).hasMatch(file.readAsStringSync())) {
        offenders.add(file.path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'TextStyle.copyWith(color: null) retains the previous color and can '
          'silently bypass button/tab foreground contrast policies.',
    );
  });

  test('dynamic brand action surfaces never hard-code white content', () {
    const sources = <String>[
      'lib/auth/terms_sheet.dart',
      'lib/settings/appearance_display.dart',
      'lib/settings/accent_color_picker_view.dart',
      'lib/settings/keyword_blocker_view.dart',
      'lib/chat/location_picker_view.dart',
      'lib/chat/channel_invite_links_view.dart',
      'lib/chat/sticker_set_detail_view.dart',
      'lib/chat/message_delete_options_sheet.dart',
      'lib/chat/chat_picker_view.dart',
      'lib/chats/chat_row_view.dart',
      'lib/chat/chat_scroll_overlays.dart',
      'lib/components/download_indicator_button.dart',
      'lib/miniapp/mini_app_theme.dart',
    ];
    final offenders = <String>[];
    for (final path in sources) {
      final source = File(path).readAsStringSync();
      if (source.contains('Colors.white') ||
          source.contains('#ffffff') ||
          source.contains('0xFFFFFFFF')) {
        offenders.add(path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'These surfaces use theme/server colors and must resolve content '
          'through readableForeground instead of assuming a dark background.',
    );
    final themeSource = File('lib/theme/app_theme.dart').readAsStringSync();
    expect(themeSource, contains('class OutgoingBubblePalette'));
    expect(themeSource, isNot(contains('static Color bubbleOutgoing')));
    for (final path in const [
      'lib/chat/message_bubble.dart',
      'lib/chat/message_bubble_chrome.dart',
      'lib/chat/message_forward_header.dart',
      'lib/chat/message_reaction_chip.dart',
      'lib/chat/chat_view.dart',
    ]) {
      expect(
        File(path).readAsStringSync(),
        isNot(matches(RegExp(r'outgoing\s*\?\s*Colors\.white'))),
        reason: '$path must derive outgoing content from outgoingBubble.',
      );
      expect(
        File(path).readAsStringSync(),
        isNot(contains('AppTheme.bubbleOutgoing')),
      );
    }
  });

  test('custom text glass buttons cannot bypass the shared shape policy', () {
    const adapter = 'lib/components/navo_glass_components.dart';
    final offenders = <String>[];
    for (final file in dartSources()) {
      final relative = file.path.replaceFirst('${Directory.current.path}/', '');
      if (relative == adapter) continue;
      if (RegExp(
        r'\b(?:glass\.)?GlassButton\.custom\s*\(',
      ).hasMatch(file.readAsStringSync())) {
        offenders.add(relative);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Text and full-width glass actions must use NavoGlassButton so the '
          'package default LiquidOval cannot stretch into a flat ellipse.',
    );

    final adapterSource = File(adapter).readAsStringSync();
    expect(adapterSource, contains('shape: glassShapeFor('));
    expect(adapterSource, contains('readableForeground('));
    expect(
      adapterSource,
      contains('fill: prominent || !effectiveEnabled ? stableFill : null'),
    );
    expect(
      adapterSource,
      contains('backerColor: prominent ? stableFill : null'),
    );
    expect(adapterSource, contains('style: glass.GlassButtonStyle.filled'));
    expect(
      adapterSource,
      contains('IgnorePointer(ignoring: !effectiveEnabled'),
    );
  });

  test('app-owned action pickers use the shared accessible overlay route', () {
    final offenders = <String>[];
    final legacyOverlay = RegExp(
      r'\b(?:showCupertinoModalPopup|CupertinoActionSheet|showModalBottomSheet)\b',
    );
    for (final file in dartSources()) {
      final source = file.readAsStringSync();
      if (legacyOverlay.hasMatch(source) &&
          file.path != 'lib/components/confirm_dialog.dart') {
        offenders.add(file.path);
      }
    }
    expect(offenders, isEmpty);

    final overlays = File(
      'lib/components/confirm_dialog.dart',
    ).readAsStringSync();
    expect(overlays, contains('showOverlayRoute<T>'));
    final frame = File('lib/components/overlay_frame.dart').readAsStringSync();
    expect(frame, contains('quality: spec.quality'));
    expect(frame, contains('final frame = spec.plain'));
    expect(frame, contains('await route.completed'));
  });
}
