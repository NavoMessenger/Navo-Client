import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/community_passport/profile_badges.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_views.dart';

void main() {
  CommunityBadgeClaim fixture() => CommunityBadgeClaim(
    id: 'claim-id',
    publicToken: 'token',
    serialNumber: 100000,
    claimedAt: DateTime.utc(2026),
    campaign: CommunityBadgeCampaign(
      id: 'campaign-id',
      publicToken: 'token',
      chatId: -1001,
      chatTitle: 'A long community name that must not hide the serial',
      chatUsername: '',
      isChannel: false,
      badgeTitle: 'Founding community member',
      tagline: '',
      style: CommunityBadgeStyle.aurora,
      supply: 100000,
      claimedCount: 1,
      status: 'active',
      createdAt: DateTime.utc(2026),
    ),
  );
  testWidgets(
    'compact cards keep serial visible and visitors have no manage action',
    (tester) async {
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 152,
                height: 246,
                child: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.5),
                  ),
                  child: ProfileBadgeCollectionTile(
                    claim: fixture(),
                    worn: true,
                    onOpen: () => opened = true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('#100000'), findsOneWidget);
      expect(find.byType(NavoGlassIconButton), findsNothing);
      await tester.tap(find.text('#100000'));
      expect(opened, isTrue);
    },
  );
  testWidgets('own card exposes a separate management action', (tester) async {
    var managed = false;
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 246,
            child: ProfileBadgeCollectionTile(
              claim: fixture(),
              worn: false,
              showManage: true,
              onOpen: () => opened = true,
              onManage: () => managed = true,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(NavoGlassIconButton));
    expect(managed, isTrue);
    expect(opened, isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets('three column phone tile does not overflow', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 98,
            height: 120,
            child: ProfileBadgeCollectionTile(
              claim: fixture(),
              worn: true,
              showManage: true,
              onManage: () {},
              onOpen: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
  test('detail defaults never grant ownership', () {
    final campaign = fixture().campaign;
    // Both direct detail pages and sheet helpers start with no management rights.
    // Real ownership is checked against the active account before enabling it.
    expect(
      CommunityBadgeShareView(campaign: campaign, claim: fixture()).isOwnClaim,
      isFalse,
    );
  });
}
