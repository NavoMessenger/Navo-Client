import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_catalog.dart';
import 'package:navo/community_passport/community_badge_models.dart';

CommunityBadgeCampaign badge(
  String id, {
  bool targeted = false,
  bool claimed = false,
  String status = 'active',
  int count = 0,
  DateTime? expires,
}) => CommunityBadgeCampaign.fromJson({
  'id': id,
  'distribution': targeted ? 'targeted' : 'public',
  'claimed_by_me': claimed,
  'status': status,
  'supply': 10,
  'claimed_count': count,
  'expires_at': expires?.toIso8601String(),
});

void main() {
  test('refresh and pagination preserve order and deduplicate IDs', () async {
    final cursors = <String?>[];
    final catalog = CommunityBadgeCatalog(
      loadPage: (cursor) async {
        cursors.add(cursor);
        return cursor == null
            ? CommunityBadgePage(
                items: [badge('a'), badge('b')],
                nextCursor: 'b',
              )
            : CommunityBadgePage(items: [badge('b'), badge('c')]);
      },
    );
    await catalog.refresh();
    await catalog.loadMore();
    expect(cursors, [null, 'b']);
    expect(catalog.items.map((b) => b.id), ['a', 'b', 'c']);
    expect(catalog.nextCursor, isNull);
    catalog.dispose();
  });

  test(
    'failed refresh retains data; successful empty refresh is distinct',
    () async {
      var attempt = 0;
      final catalog = CommunityBadgeCatalog(
        loadPage: (_) async {
          if (++attempt == 2) throw StateError('offline');
          return CommunityBadgePage(items: attempt == 1 ? [badge('a')] : []);
        },
      );
      await catalog.refresh();
      await catalog.refresh();
      expect(catalog.failed, isTrue);
      expect(catalog.items, hasLength(1));
      await catalog.refresh();
      expect(catalog.failed, isFalse);
      expect(catalog.loaded, isTrue);
      expect(catalog.items, isEmpty);
      catalog.dispose();
    },
  );

  test(
    'account reset rejects pending results and disposal rejects completion',
    () async {
      final pending = Completer<CommunityBadgePage>();
      final catalog = CommunityBadgeCatalog(loadPage: (_) => pending.future);
      final work = catalog.refresh();
      catalog.reset();
      pending.complete(
        CommunityBadgePage(items: [badge('private', targeted: true)]),
      );
      await work;
      expect(catalog.items, isEmpty);
      expect(catalog.loaded, isFalse);
      catalog.dispose();
    },
  );

  test(
    'identity expiry during pagination removes targeted awards before public restart',
    () async {
      var call = 0;
      final catalog = CommunityBadgeCatalog(
        loadPage: (_) async {
          call++;
          if (call == 1)
            return CommunityBadgePage(
              items: [badge('private', targeted: true)],
              nextCursor: 'private',
              identityVerified: true,
            );
          return CommunityBadgePage(items: [badge('public')]);
        },
      );
      await catalog.refresh();
      await catalog.loadMore();
      expect(call, 3);
      expect(catalog.identityVerified, isFalse);
      expect(catalog.items.map((b) => b.id), ['public']);
      catalog.dispose();
    },
  );

  test(
    'catalogue status preserves owned, expired, paused, closed and sold out states',
    () {
      final now = DateTime.utc(2026, 10, 16);
      expect(
        communityBadgeStatusKey(badge('a', claimed: true), now: now),
        'badgeGrantClaimed',
      );
      expect(
        communityBadgeStatusKey(badge('a', expires: now), now: now),
        'badgeCatalogExpired',
      );
      expect(
        communityBadgeStatusKey(badge('a', status: 'paused'), now: now),
        'badgeCatalogPaused',
      );
      expect(
        communityBadgeStatusKey(badge('a', status: 'closed'), now: now),
        'badgeCatalogClosed',
      );
      expect(
        communityBadgeStatusKey(badge('a', count: 10), now: now),
        'badgeCatalogSoldOut',
      );
      expect(
        communityBadgeStatusKey(badge('a'), now: now),
        'badgeCatalogAvailable',
      );
    },
  );
}
