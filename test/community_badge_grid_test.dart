import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_catalog.dart';
import 'package:navo/community_passport/community_badge_collection_grid.dart';
import 'package:navo/community_passport/community_badge_collection_tile.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_badges_tab.dart';
import 'package:navo/l10n/app_localizations.dart';

CommunityBadgeCampaign campaign(int index, {bool channel = false}) =>
    CommunityBadgeCampaign(
      id: 'campaign-$index',
      publicToken: 'token-$index',
      chatId: -1001,
      chatTitle: 'Community',
      chatUsername: '',
      isChannel: channel,
      badgeTitle: 'Founding member $index',
      tagline: 'A community badge',
      style: CommunityBadgeStyle.aurora,
      supply: 5000,
      claimedCount: 97,
      status: 'active',
      claimedByMe: index == 0,
      createdAt: DateTime.utc(2026),
    );

void main() {
  for (final channel in [false, true]) {
    testWidgets(
      '${channel ? 'channel' : 'group'} uses shared collectible cards and counts',
      (tester) async {
        final catalog = CommunityBadgeCatalog(
          loadPage: (_) async => throw UnimplementedError(),
        );
        addTearDown(catalog.dispose);
        catalog.items = List.generate(6, (i) => campaign(i, channel: channel));
        catalog.identityVerified = true;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: CommunityBadgesTab(catalog: catalog)),
          ),
        );
        expect(find.byType(CommunityBadgeCollectionGrid), findsOneWidget);
        expect(find.byType(CommunityBadgeCollectionCard), findsWidgets);
        expect(find.byType(Card), findsNothing);
        expect(find.text('97/5000'), findsWidgets);
        expect(find.text('#0097'), findsNothing);
        final cards = find.byType(CommunityBadgeCollectionCard);
        final first = tester.getRect(cards.at(0));
        final second = tester.getRect(cards.at(1));
        expect(first.top, second.top);
        expect(first.width, second.width);
        expect(first.width / first.height, closeTo(.82, .001));
        expect(tester.takeException(), isNull);
        final claimed = tester.widget<CommunityBadgeCollectionCard>(
          cards.first,
        );
        expect(claimed.indicatorLabel, AppStrings.t('badgeGrantClaimed'));
        expect(claimed.showManage, isFalse);
      },
    );
  }
  testWidgets(
    'campaign and personal cards have identical layout and independent actions',
    (tester) async {
      final item = campaign(0);
      final claim = CommunityBadgeClaim(
        id: 'claim',
        publicToken: 'token',
        serialNumber: 4,
        claimedAt: DateTime.utc(2026),
        campaign: item,
      );
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 152,
                  height: 185.37,
                  child: ProfileBadgeCollectionTile(
                    claim: claim,
                    worn: false,
                    onOpen: () => opened++,
                  ),
                ),
                SizedBox(
                  width: 152,
                  height: 185.37,
                  child: CommunityBadgeCollectionCard(
                    campaign: item,
                    topLabel: '97/5000',
                    onOpen: () => opened++,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final images = find.byType(ProfileBadgeImage);
      expect(tester.getSize(images.first), tester.getSize(images.last));
      expect(find.text('#0004'), findsOneWidget);
      await tester.tap(find.text('97/5000'));
      await tester.tap(find.text('#0004'));
      expect(opened, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('pagination appends cards without replacing the grid', (
    tester,
  ) async {
    String? requested;
    final catalog = CommunityBadgeCatalog(
      loadPage: (cursor) async {
        requested = cursor;
        return CommunityBadgePage(identityVerified: true, items: [campaign(1)]);
      },
    );
    addTearDown(catalog.dispose);
    catalog.items = [campaign(0)];
    catalog.identityVerified = true;
    catalog.nextCursor = 'next';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CommunityBadgesTab(catalog: catalog)),
      ),
    );
    await tester.tap(find.text(AppStrings.t('badgeCatalogMore')));
    await tester.pumpAndSettle();
    expect(requested, 'next');
    expect(catalog.items.length, 2);
    expect(find.byType(CommunityBadgeCollectionCard), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
  for (final width in [390.0, 1000.0]) {
    testWidgets('shared grid fits $width with scaled text', (tester) async {
      tester.view.physicalSize = Size(width, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (const bool.fromEnvironment('BADGE_GRID_SCREENSHOTS')) {
        await tester.runAsync(() async {
          final path = File('/System/Library/Fonts/Supplemental/Arial.ttf');
          if (path.existsSync()) {
            await (FontLoader('BadgeQA')..addFont(
                  Future.value(ByteData.sublistView(path.readAsBytesSync())),
                ))
                .load();
          }
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
        });
      }
      final capture = GlobalKey();
      final catalog = CommunityBadgeCatalog(
        loadPage: (_) async => throw UnimplementedError(),
      );
      addTearDown(catalog.dispose);
      catalog.items = List.generate(8, (i) => campaign(i));
      catalog.identityVerified = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            fontFamily: const bool.fromEnvironment('BADGE_GRID_SCREENSHOTS')
                ? 'BadgeQA'
                : null,
          ),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 760),
                textScaler: const TextScaler.linear(1.3),
              ),
              child: RepaintBoundary(
                key: capture,
                child: ColoredBox(
                  color: const Color(0xFFF2F2F7),
                  child: CommunityBadgesTab(catalog: catalog),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('BADGE_GRID_SCREENSHOTS')) {
        await tester.runAsync(() async {
          final boundary =
              capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory('docs/validation/profile-badge-grid')
            ..createSync(recursive: true);
          File(
            '${dir.path}/group-${width.toInt()}.png',
          ).writeAsBytesSync(data!.buffer.asUint8List());
          image.dispose();
        });
      }
    });
  }
  testWidgets('catalog retry and pagination stay outside grid cells', (
    tester,
  ) async {
    var calls = 0;
    final catalog = CommunityBadgeCatalog(
      loadPage: (_) async {
        calls++;
        throw Exception('offline');
      },
    );
    addTearDown(catalog.dispose);
    catalog.failed = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CommunityBadgesTab(catalog: catalog)),
      ),
    );
    expect(find.text(AppStrings.t('badgeCatalogBind')), findsNothing);
    await tester.tap(find.text(AppStrings.t('badgeCatalogRetry')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.byType(CommunityBadgeCollectionCard), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
