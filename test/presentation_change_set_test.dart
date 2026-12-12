import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/presentation_change_set.dart';

void main() {
  test('an untouched presentation reports no changes', () {
    final tracker = PresentationChangeTracker<String>();

    expect(tracker.changed, isFalse);
    expect(tracker.snapshot.changed, isFalse);
    expect(tracker.snapshot.requiresReconcile, isFalse);
  });

  test('successful mutations accumulate independently of route result', () {
    final before = PresentationChangeDiagnostics.debugSnapshot;
    final tracker = PresentationChangeTracker<String>()
      ..record(PresentationMutationKind.updated, 'gift-1', value: 'updated')
      ..record(PresentationMutationKind.removed, 'gift-2')
      ..markAffected('cover', requiresReconcile: true);

    final changes = tracker.snapshot;
    expect(changes.changed, isTrue);
    expect(changes.mutations, hasLength(2));
    expect(changes.affectedKeys, containsAll(['gift-1', 'gift-2', 'cover']));
    expect(changes.requiresReconcile, isTrue);
    final after = PresentationChangeDiagnostics.debugSnapshot;
    expect(
      after['successful_mutations'],
      (before['successful_mutations'] ?? 0) + 2,
    );
    expect(
      after['reconcile_requests'],
      (before['reconcile_requests'] ?? 0) + 1,
    );
  });

  test('known presentation callers do not refresh after a no-op close', () {
    final giftWall = File('lib/gift/gift_wall.dart').readAsStringSync();
    final profile = File(
      'lib/profile/profile_detail_view.dart',
    ).readAsStringSync();
    final inviteLinks = File(
      'lib/chat/channel_invite_links_view.dart',
    ).readAsStringSync();
    final chatInfo = File('lib/chat/chat_info_view.dart').readAsStringSync();
    final chatList = File('lib/chats/chat_list_view.dart').readAsStringSync();

    expect(
      giftWall,
      isNot(
        contains('await _load(reset: true);\n  }\n\n  void _openLocalDetail'),
      ),
    );
    expect(
      profile,
      contains(
        'if (changes.requiresReconcile) await _refreshPinnedProfileGifts();',
      ),
    );
    expect(
      inviteLinks,
      isNot(
        contains('    await _load();\n  }\n\n  Future<void> _openAdminLinks'),
      ),
    );
    expect(chatInfo, contains('if (mounted && changes.changed)'));
    expect(
      chatList,
      isNot(contains('if (mounted) unawaited(_loadProxyStatus());')),
    );
  });
}
