import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_card.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/l10n/app_localizations.dart';

void main() {
  testWidgets('community name and serial fit a compact share card', (
    tester,
  ) async {
    final campaign = CommunityBadgeCampaign(
      id: 'id',
      publicToken: '00000000-0000-4000-8000-000000000001',
      chatId: -1001,
      chatTitle: 'A very long community name with several words 社区名称',
      chatUsername: '',
      isChannel: false,
      badgeTitle: 'Founding Member',
      tagline: 'Community first',
      style: CommunityBadgeStyle.aurora,
      edition: 3,
      isTargeted: true,
      supply: 100000,
      claimedCount: 99999,
      status: 'active',
      createdAt: DateTime.utc(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Center(
              child: SizedBox(
                width: 320,
                child: CommunityBadgeCard(
                  campaign: campaign,
                  serialNumber: 100000,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text(campaign.chatTitle), findsNWidgets(2));
    expect(find.text('#100000'), findsWidgets);
    expect(
      find.text(AppStrings.t('badgeSeriesEdition', {'value1': 3})),
      findsOneWidget,
    );
    // The owner's claim card states eligibility; a collected card shows its serial.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 320,
              child: CommunityBadgeCard(campaign: campaign),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      find.text(AppStrings.t('badgeDistribution_targeted')),
      findsOneWidget,
    );
  });
}
