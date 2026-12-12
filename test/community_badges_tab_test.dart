import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_catalog.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_badges_tab.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/profile/peer_profile/peer_profile_shell.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  testWidgets('public badges stay visible before recipient verification', (
    tester,
  ) async {
    var verified = false;
    final catalog = CommunityBadgeCatalog(
      loadPage: (_) async => CommunityBadgePage(
        identityVerified: verified,
        items: [
          CommunityBadgeCampaign.fromJson({
            'id': 'public',
            'badge_title': 'Public badge',
            'supply': 10,
          }),
        ],
      ),
    );
    addTearDown(catalog.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CommunityBadgesTab(catalog: catalog)),
      ),
    );
    final recipientEntry = find.text(AppStrings.t('badgeCatalogBind'));
    expect(recipientEntry, findsNothing);
    await catalog.refresh();
    await tester.pump();
    expect(recipientEntry, findsOneWidget);
    expect(find.text('Public badge'), findsOneWidget);
    verified = true;
    await catalog.refresh();
    await tester.pump();
    expect(recipientEntry, findsNothing);
    expect(find.text('Public badge'), findsOneWidget);
  });

  testWidgets(
    'community cards show claimed quantity and unavailable history with retry',
    (tester) async {
      var failed = false;
      final catalog = CommunityBadgeCatalog(
        loadPage: (_) async {
          if (failed) throw StateError('offline');
          return CommunityBadgePage(
            identityVerified: true,
            items: [
              CommunityBadgeCampaign.fromJson({
                'id': 'a',
                'badge_title': 'Expired award',
                'supply': 10,
                'claimed_count': 4,
                'expires_at': '2020-01-01T00:00:00Z',
              }),
              CommunityBadgeCampaign.fromJson({
                'id': 'b',
                'badge_title': 'Finished award',
                'supply': 10,
                'claimed_count': 10,
              }),
            ],
          );
        },
      );
      await catalog.refresh();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(body: CommunityBadgesTab(catalog: catalog)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Expired award'), findsOneWidget);
      expect(find.text('4/10'), findsOneWidget);
      expect(find.text('10/10'), findsOneWidget);
      expect(find.text(AppStrings.t('badgeCatalogExpired')), findsOneWidget);
      expect(find.text(AppStrings.t('badgeCatalogSoldOut')), findsOneWidget);
      failed = true;
      await catalog.refresh();
      await tester.pump();
      expect(find.text('Expired award'), findsOneWidget);
      expect(find.text(AppStrings.t('badgeCatalogRetry')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      catalog.dispose();
    },
  );

  testWidgets(
    'adding community badges asynchronously preserves the selected media tab',
    (tester) async {
      var hasBadges = false;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return PeerProfileShell(
                title: 'Community',
                subtitle: 'Group',
                photo: null,
                actions: const [],
                onAction: (_) {},
                infoRows: const [],
                initialTab: 1,
                tabs: [
                  if (hasBadges)
                    const PeerProfileTabSpec(
                      kind: PeerProfileTabKind.badges,
                      labelKey: AppStringKeys.peerProfileTabBadges,
                    ),
                  const PeerProfileTabSpec(
                    kind: PeerProfileTabKind.media,
                    labelKey: AppStringKeys.peerProfileTabMedia,
                  ),
                  const PeerProfileTabSpec(
                    kind: PeerProfileTabKind.files,
                    labelKey: AppStringKeys.peerProfileTabFiles,
                  ),
                ],
                tabBuilder: (_, kind) =>
                    ListView(children: [Text('${kind.name}-content')]),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NavoGlassTabBar>(find.byType(NavoGlassTabBar))
            .controller
            .index,
        1,
      );
      update(() => hasBadges = true);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NavoGlassTabBar>(find.byType(NavoGlassTabBar))
            .controller
            .index,
        2,
      );
      expect(find.text('files-content').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final manuallySelected in [false, true]) {
    testWidgets(
      'late badges become default unless user selected a tab: $manuallySelected',
      (tester) async {
        var hasBadges = false;
        late StateSetter update;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return PeerProfileShell(
                  title: 'Group / channel',
                  subtitle: 'Community',
                  photo: null,
                  actions: const [],
                  onAction: (_) {},
                  infoRows: const [],
                  preferredInitialTabKind: PeerProfileTabKind.badges,
                  tabs: [
                    if (hasBadges)
                      const PeerProfileTabSpec(
                        kind: PeerProfileTabKind.badges,
                        labelKey: AppStringKeys.peerProfileTabBadges,
                      ),
                    const PeerProfileTabSpec(
                      kind: PeerProfileTabKind.media,
                      labelKey: AppStringKeys.peerProfileTabMedia,
                    ),
                    const PeerProfileTabSpec(
                      kind: PeerProfileTabKind.files,
                      labelKey: AppStringKeys.peerProfileTabFiles,
                    ),
                  ],
                  tabBuilder: (_, kind) =>
                      ListView(children: [Text('${kind.name}-content')]),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        NavoGlassTabBar bar() =>
            tester.widget<NavoGlassTabBar>(find.byType(NavoGlassTabBar));
        expect(
          bar().controller.index,
          0,
        ); // No badges: original media fallback.
        if (manuallySelected) {
          bar().controller.index = 1;
          await tester.pumpAndSettle();
        }
        update(() => hasBadges = true);
        await tester.pumpAndSettle();
        expect(bar().controller.index, manuallySelected ? 2 : 0);
        expect(
          find
              .text(manuallySelected ? 'files-content' : 'badges-content')
              .hitTestable(),
          findsOneWidget,
        );
        // User can leave the default; later rebuilds must not pull them back.
        bar().controller.index = 1;
        await tester.pumpAndSettle();
        update(() {});
        await tester.pumpAndSettle();
        expect(bar().controller.index, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
