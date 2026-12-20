import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ads/owner_ad_card.dart';
import 'package:navo/ads/owner_ad_carousel.dart';
import 'package:navo/ads/owner_ad_controller.dart';
import 'package:navo/ads/owner_ad_creative.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/confirm_dialog.dart';
import 'package:navo/components/display_image.dart';
import 'package:navo/components/navo_glass_components.dart';

void main() {
  group('OwnerAdCreative', () {
    test('fromJson is tolerant of missing fields and defaults slot fields', () {
      final creative = OwnerAdCreative.fromJson(const {});
      expect(creative.id, 0);
      expect(creative.title, '');
      expect(creative.enabled, isTrue);
      expect(creative.slotType, 'feed');
      expect(creative.actionType, 'link');
    });

    test('fromJson parses slot_type and action_type', () {
      final creative = OwnerAdCreative.fromJson({
        'id': 7,
        'chat_id': -100123,
        'title': 'My ad',
        'slot_type': 'bottom',
        'action_type': 'send_text',
        'enabled': false,
      });
      expect(creative.slotType, 'bottom');
      expect(creative.actionType, 'send_text');
      expect(creative.enabled, isFalse);
    });

    test('toUpsertJson follows the RPC contract', () {
      const creative = OwnerAdCreative(
        id: 3,
        chatId: -1001,
        ownerTg: 9,
        title: 'T',
        text: 'X',
        ctaUrl: 'https://t.me/x',
        slotType: 'banner',
      );
      final json = creative.toUpsertJson();
      expect(json['p_id'], 3);
      expect(json['p_chat_id'], -1001);
      expect(json['p_slot_type'], 'banner');
      expect(json['p_action_type'], 'link');
    });
  });

  group('owner ad rotation by slot type', () {
    OwnerAdCreative ad(
      int id, {
      String slotType = 'feed',
      bool enabled = true,
      String status = 'active',
    }) => OwnerAdCreative(
      id: id,
      title: 'ad$id',
      slotType: slotType,
      enabled: enabled,
      status: status,
    );

    test('ownerAdsForSlotType filters by slot, enabled and active', () {
      final list = [
        ad(1, slotType: 'banner'),
        ad(2),
        ad(3, enabled: false),
        ad(4, status: 'hidden'),
        ad(5, slotType: 'bottom'),
      ];
      final feed = ownerAdsForSlotType(list, 'feed');
      expect(feed.map((c) => c.id), [2]);
      expect(ownerAdsForSlotType(list, 'banner').map((c) => c.id), [1]);
      expect(ownerAdsForSlotType(list, 'interstitial'), isEmpty);
    });

    test('ownerAdForSlotType returns the creative at the slot index', () {
      final list = [ad(1), ad(2, enabled: false), ad(3)];
      expect(ownerAdForSlotType(list, 'feed', 0)!.id, 1);
      expect(ownerAdForSlotType(list, 'feed', 1)!.id, 3);
      expect(ownerAdForSlotType(list, 'feed', 2), isNull);
      expect(ownerAdForSlotType(list, 'feed', 3), isNull);
      expect(ownerAdForSlotType(list, 'banner', 0), isNull);
      expect(ownerAdForSlotType(list, 'feed', -1), isNull);
    });

    test('bottom bar layout never duplicates creatives', () {
      final list = [
        ad(1, slotType: 'bottom'),
        ad(2, slotType: 'bottom'),
        ad(3, slotType: 'bottom'),
      ];
      final ids = [
        for (var i = 0; i < ownerAdMaxBottomButtons; i++)
          ownerAdForSlotType(list, 'bottom', i)?.id,
      ];
      expect(ids, [1, 2, 3, null, null]);
    });

    test('nextForSlotType rotates across sessions per slot', () {
      final list = [ad(1, slotType: 'banner'), ad(2, slotType: 'banner')];
      expect(nextForSlotType(list, 'banner', 0)!.id, 1);
      expect(nextForSlotType(list, 'banner', 1)!.id, 2);
      expect(nextForSlotType(list, 'banner', 2)!.id, 1);
      expect(nextForSlotType(list, 'feed', 0), isNull);
    });

    test('creatable slots: feed only for channels, bottom excluded', () {
      expect(ownerAdCreatableSlots(isChannel: true), [
        'banner',
        'feed',
        'interstitial',
      ]);
      expect(ownerAdCreatableSlots(isChannel: false), [
        'banner',
        'interstitial',
      ]);
      expect(
        ownerAdCreatableSlots(isChannel: false),
        isNot(contains(OwnerAdSlot.bottom)),
      );
    });
  });

  group('owner ad carousel', () {
    test('next index wraps around', () {
      expect(ownerCarouselNextIndex(0, 3), 1);
      expect(ownerCarouselNextIndex(1, 3), 2);
      expect(ownerCarouselNextIndex(2, 3), 0);
      expect(ownerCarouselNextIndex(0, 0), 0);
    });

    test('autoplay requires multiple items and animations enabled', () {
      expect(
        ownerCarouselAutoplay(count: 1, disableAnimations: false),
        isFalse,
      );
      expect(ownerCarouselAutoplay(count: 2, disableAnimations: false), isTrue);
      expect(ownerCarouselAutoplay(count: 2, disableAnimations: true), isFalse);
    });
  });

  group('owner ad links', () {
    test('normalizeOwnerAdLink keeps the supplied domain', () {
      expect(
        normalizeOwnerAdLink('navo.social/navo_bot'),
        'https://navo.social/navo_bot',
      );
      expect(normalizeOwnerAdLink('@navo_bot'), 'https://t.me/navo_bot');
      expect(normalizeOwnerAdLink(' @Foo_Bar '), 'https://t.me/Foo_Bar');
      expect(normalizeOwnerAdLink('@x'), '');
    });

    test('normalizeOwnerAdLink accepts http/https only', () {
      expect(normalizeOwnerAdLink('https://t.me/navo'), 'https://t.me/navo');
      expect(normalizeOwnerAdLink('http://example.com'), 'http://example.com');
      expect(normalizeOwnerAdLink('javascript:alert(1)'), '');
      expect(normalizeOwnerAdLink('data:text/html,x'), '');
      expect(normalizeOwnerAdLink(''), '');
    });

    test('bottom button cap is 5', () {
      expect(ownerAdMaxBottomButtons, 5);
    });
  });

  group('OwnerAdBottomBar', () {
    OwnerAdCreative bottomButton(int id, String label) => OwnerAdCreative(
      id: id,
      title: label,
      ctaLabel: label,
      slotType: OwnerAdSlot.bottom,
    );

    Widget wrap(OwnerAdBottomBar bar) => MaterialApp(home: Scaffold(body: bar));

    testWidgets('renders an equal-width single row without scroll or Wrap', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          OwnerAdBottomBar(
            buttons: [
              for (var i = 1; i <= 5; i++) bottomButton(i, '长标签按钮 $i 超长超长'),
            ],
            onTap: (_) {},
          ),
        ),
      );
      final bar = find.byType(OwnerAdBottomBar);
      expect(bar, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.byType(SingleChildScrollView)),
        findsNothing,
      );
      expect(
        find.descendant(of: bar, matching: find.byType(Wrap)),
        findsNothing,
      );
      final pills = find.descendant(
        of: bar,
        matching: find.byType(NavoGlassButton),
      );
      expect(pills, findsNWidgets(5));
      final widths = [
        for (var i = 0; i < 5; i++) tester.getSize(pills.at(i)).width,
      ];
      for (final w in widths) {
        expect(w, closeTo(widths.first, 0.1));
      }
      final texts = tester.widgetList<Text>(
        find.descendant(of: bar, matching: find.byType(Text)),
      );
      expect(texts, hasLength(5));
      for (final t in texts) {
        expect(t.maxLines, 1);
        expect(t.overflow, TextOverflow.ellipsis);
      }
    });

    testWidgets('buttons fill the row width like the message input row', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          OwnerAdBottomBar(
            buttons: [bottomButton(1, '超长' * 60)],
            onTap: (_) {},
          ),
        ),
      );
      final barWidth = tester.getSize(find.byType(OwnerAdBottomBar)).width;
      final pillWidth = tester.getSize(find.byType(NavoGlassButton)).width;
      // 默认 horizontalInset=8：按钮铺满去掉水平边距后的整行宽度。
      expect(pillWidth, closeTo(barWidth - 16, 0.1));
    });

    testWidgets('empty buttons renders nothing and tap invokes onTap', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(OwnerAdBottomBar(buttons: const [], onTap: (_) {})),
      );
      expect(find.byType(NavoGlassButton), findsNothing);

      OwnerAdCreative? tapped;
      await tester.pumpWidget(
        wrap(
          OwnerAdBottomBar(
            buttons: [bottomButton(9, '点击我')],
            onTap: (c) => tapped = c,
          ),
        ),
      );
      await tester.tap(find.text('点击我'));
      expect(tapped?.id, 9);
    });
  });

  group('closable owner ads', () {
    const creative = OwnerAdCreative(
      id: 88,
      title: 'Owner promotion',
      text: 'Example',
      mediaUrl: 'https://preview.invalid/owner.jpg',
      slotType: OwnerAdSlot.banner,
    );

    testWidgets('banner reports one explicit close', (tester) async {
      var closes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 60,
              child: OwnerAdBannerCard(
                creative: creative,
                onClose: () => closes++,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(DisplayImage), findsOneWidget);
      await tester.tap(find.byIcon(NavoGlyph.xmark));
      expect(closes, 1);
    });

    testWidgets('feed card exposes an explicit close callback', (tester) async {
      var closes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 300,
              child: OwnerAdCard(
                creative: creative,
                fill: true,
                onClose: () => closes++,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(DisplayImage), findsOneWidget);
      await tester.tap(find.byIcon(NavoGlyph.xmark));
      expect(closes, 1);
    });

    testWidgets('interstitial distinguishes close from CTA navigation', (
      tester,
    ) async {
      OwnerAdInterstitialAction? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showGlassModalPanel<OwnerAdInterstitialAction>(
                    context: context,
                    maxWidth: 480,
                    builder: (_) =>
                        const OwnerAdInterstitialDialog(creative: creative),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(DisplayImage), findsOneWidget);
      await tester.tap(find.byIcon(NavoGlyph.xmark));
      await tester.pumpAndSettle();
      expect(result, OwnerAdInterstitialAction.dismissed);
    });
  });
}
