import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/community_passport/community_badge_engagement.dart';
import 'package:navo/community_passport/community_badge_models.dart';

void main() {
  final previousLocale = Intl.defaultLocale;
  tearDown(() => Intl.defaultLocale = previousLocale);
  test(
    'purpose templates contain the community and meaningful editable briefs',
    () {
      for (final locale in ['en', 'zh_Hans']) {
        Intl.defaultLocale = locale;
        for (final purpose in CommunityBadgePurpose.values.where(
          (p) => p != CommunityBadgePurpose.custom,
        )) {
          final template = badgePurposeTemplate(purpose, 'Community Atlas');
          expect(template.title, isNot(contains('badgePurpose')));
          expect(template.tagline, isNotEmpty);
          expect(template.brief, contains('Community Atlas'));
          expect(template.brief.characters.length, inInclusiveRange(8, 400));
        }
      }
    },
  );
  CommunityBadgeCampaign fixture({bool targeted = false}) =>
      CommunityBadgeCampaign.fromJson({
        'id': '00000000-0000-4000-8000-000000000001',
        'public_token': '00000000-0000-4000-8000-000000000002',
        'chat_id': -100,
        'chat_title': List.filled(100, '社区✨').join(),
        'badge_title': List.filled(100, '纪念🏅').join(),
        'tagline': List.filled(80, '感谢').join(),
        'purpose': 'contribution',
        'distribution': targeted ? 'targeted' : 'public',
        'series_id': 'series-root',
        'edition': 3,
      });
  test('personal captions preserve the proof URL and respect UTF-16 limits', () {
    Intl.defaultLocale = 'zh_Hans';
    const url =
        'https://www.navo.im/pass.html?claim=00000000-0000-4000-8000-000000000003';
    final text = badgeDistributionCaption(
      fixture(targeted: true),
      personalUrl: url,
      serial: 42,
      maxLength: 240,
    );
    expect(text.length, lessThanOrEqualTo(240));
    expect(text.endsWith(url), isTrue);
    expect(text, contains('#0042'));
    expect(text, isNot(contains('badgePersonalCaption')));
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit >= 0xD800 && unit <= 0xDBFF) {
        expect(i + 1, lessThan(text.length));
        expect(text.codeUnitAt(++i), inInclusiveRange(0xDC00, 0xDFFF));
      }
    }
  });
  test(
    'targeted share text explains eligibility without leaking recipient names',
    () {
      Intl.defaultLocale = 'en';
      final campaign = fixture(targeted: true);
      final caption = badgeDistributionCaption(campaign);
      expect(caption, contains('Assigned accounts'));
      expect(caption.endsWith(campaign.claimUrl), isTrue);
      expect(campaign.purpose, CommunityBadgePurpose.contribution);
      expect(campaign.isTargeted, isTrue);
      expect(campaign.edition, 3);
      expect(campaign.seriesId, 'series-root');
      expect(fixture().isTargeted, isFalse);
    },
  );

  test('collector invites point to the public claim page', () {
    Intl.defaultLocale = 'en';
    final campaign = fixture();
    final caption = badgeDistributionCaption(campaign, fromCollector: true);
    expect(caption, startsWith('I claimed'));
    expect(caption, contains('Join the community to get yours!'));
    expect(caption, endsWith(campaign.claimUrl));
    expect(
      badgeDistributionCaption(fixture(targeted: true), fromCollector: true),
      contains('Assigned accounts'),
    );
  });

  test('edited distribution text keeps one intact claim link', () {
    final link = fixture().claimUrl;
    expect(
      badgeCaptionWithClaimLink('  Welcome to our group!  ', link),
      'Welcome to our group!\n$link',
    );
    expect(
      badgeCaptionWithClaimLink('Welcome!\n$link', link),
      'Welcome!\n$link',
    );
    expect(badgeCaptionWithClaimLink('  ', link), link);
  });
}
