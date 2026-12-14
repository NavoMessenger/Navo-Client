import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/glass_visual_policy.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/profile/peer_profile/peer_profile_shell.dart';

const media = PeerProfileTabSpec(
  kind: PeerProfileTabKind.media,
  labelKey: AppStringKeys.peerProfileTabMedia,
);
const files = PeerProfileTabSpec(
  kind: PeerProfileTabKind.files,
  labelKey: AppStringKeys.peerProfileTabFiles,
);

Widget host(List<PeerProfileTabSpec> tabs, {bool reduced = false}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(
          body: PeerProfileShell(
            title: 'Profile',
            subtitle: 'online',
            photo: null,
            actions: const [],
            onAction: (_) {},
            infoRows: const [],
            tabs: tabs,
            tabBuilder: (_, kind) => ListView.builder(
              key: PageStorageKey(kind),
              primary: true,
              itemCount: 60,
              itemBuilder: (_, i) =>
                  SizedBox(height: 44, child: Text('${kind.name} $i')),
            ),
          ),
        ),
      ),
    );

void main() {
  for (final reduced in [false, true]) {
    testWidgets('profile selects real page; reduced=$reduced', (tester) async {
      await tester.pumpWidget(host([media, files], reduced: reduced));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.t(files.labelKey)));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NavoGlassTabBar>(find.byType(NavoGlassTabBar))
            .controller
            .index,
        1,
      );
      expect(find.text('files 0'), findsOneWidget);
      final pane = find.byKey(const ValueKey('peer-profile-tab-files'));
      expect(
        tester
            .widget<TickerMode>(
              find
                  .descendant(of: pane, matching: find.byType(TickerMode))
                  .first,
            )
            .enabled,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reordering tabs preserves semantic selection', (tester) async {
    await tester.pumpWidget(host([media, files]));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.t(files.labelKey)));
    await tester.pumpAndSettle();
    await tester.pumpWidget(host([files, media]));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NavoGlassTabBar>(find.byType(NavoGlassTabBar))
          .controller
          .index,
      0,
    );
    expect(find.text('files 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nested scroll collapses header while tabs remain visible', (
    tester,
  ) async {
    await tester.pumpWidget(host([media, files]));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.byType(NavoGlassTabBar)).dy;
    await tester.drag(find.text('media 0'), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byType(NavoGlassTabBar)).dy,
      lessThan(before),
    );
    expect(
      tester.getTopLeft(find.byType(NavoGlassTabBar)).dy,
      greaterThanOrEqualTo(0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('pinned profile tabs keep an opaque reading surface', (
    tester,
  ) async {
    await tester.pumpWidget(host([media, files]));
    await tester.pumpAndSettle();
    await tester.drag(find.text('media 0'), const Offset(0, -350));
    await tester.pumpAndSettle();
    final backgrounds = tester.widgetList<ColoredBox>(
      find.ancestor(
        of: find.byType(NavoGlassTabBar),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(backgrounds.any((box) => box.color.a == 1), isTrue);
  });

  testWidgets('light profile tabs use coordinated stable glass tones', (
    tester,
  ) async {
    await tester.pumpWidget(host([media, files]));
    await tester.pumpAndSettle();

    final control = tester.widget<glass.GlassSegmentedControl>(
      find.byType(glass.GlassSegmentedControl),
    );
    final context = tester.element(find.byType(NavoGlassTabBar));
    final style = glassStyleOf(context, listen: false);
    final expected = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      style: style,
      enableBlur: true,
      material: GlassMaterial.regular,
      semantic: GlassSemantic.navigation,
    );
    expect(control.settings!.glassColor, expected.glassColor);
    expect(control.settings!.blur, expected.blur);
    // The pinned canvas above is opaque; the control itself follows the
    // shared material rather than reintroducing a fixed opaque backer.
    expect(control.settings!.backerColor, isNull);
    final expectedIndicator = glassSettingsFor(
      context,
      blur: GlassBlur.thin,
      factor: 1,
      style: style,
      enableBlur: true,
      material: GlassMaterial.elevated,
      semantic: GlassSemantic.control,
      tint: AppTheme.brand,
      showHighlight: true,
    );
    expect(
      control.indicatorSettings!.glassColor,
      GlassVisualPolicy.indicator(style, expectedIndicator).glassColor,
    );
  });
}
