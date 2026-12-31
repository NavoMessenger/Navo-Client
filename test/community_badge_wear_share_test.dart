import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_actions.dart';
import 'package:navo/community_passport/community_badge_claim_actions.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _claim = CommunityBadgeClaim(
  id: 'test-claim',
  publicToken: 'abcdef12-1234-1234-1234-123456789abc',
  campaign: CommunityBadgeCampaign(
    id: 'test-campaign',
    publicToken: '12345678-1234-1234-1234-123456789abc',
    chatId: 0,
    chatTitle: 'Navo',
    chatUsername: '',
    isChannel: false,
    badgeTitle: '周末徒步',
    tagline: '一起出发',
    style: CommunityBadgeStyle.aurora,
    supply: 100,
    claimedCount: 28,
    status: 'active',
    createdAt: DateTime.utc(2026),
  ),
  serialNumber: 28,
  claimedAt: DateTime.utc(2026),
);

class _Session extends BadgeWearShareSession {
  _Session([int id = 42])
    : super(claim: _claim, account: null, slot: 1, clientId: 101, userId: id);
  @override
  bool current = true;
  int stories = 0, bios = 0, reads = 0;
  String? storyFailure, bioFailure, writeFailure, caption;
  CommunityBadgeStoryPrivacy? audience;
  Completer<void>? wait;
  String? signature = 'Navo · ${_claim.proofUrl}';
  @override
  Future<int> captionLimit() async => 200;
  @override
  Future<String?> previewBio() async {
    reads++;
    if (bioFailure != null) throw CommunityPassportException(bioFailure!);
    return signature;
  }

  @override
  Future<void> shareBio(String preview) async {
    bios++;
    expect(preview, signature);
    if (writeFailure != null) throw CommunityPassportException(writeFailure!);
  }

  @override
  Future<void> shareStory(
    GlobalKey card,
    String text,
    CommunityBadgeStoryPrivacy privacy,
  ) async {
    stories++;
    expect(card.currentContext, isNotNull);
    caption = text;
    audience = privacy;
    await wait?.future;
    if (storyFailure != null) throw CommunityPassportException(storyFailure!);
  }
}

final _story = find.byKey(const ValueKey('wear-share-story'));
final _bio = find.byKey(const ValueKey('wear-share-bio'));
final _confirm = find.byKey(const ValueKey('wear-share-confirm'));
final _skip = find.byKey(const ValueKey('wear-share-skip'));

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t, _Session session, {double scale = 1}) async {
  await t.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => session.show(context),
            child: const Text('wear'),
          ),
        ),
      ),
    ),
  );
  await _tap(t, find.text('wear'));
  expect(find.byType(BadgeWearShareSheet), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('no space leaves story-only sharing available', (t) async {
    final s = _Session()..bioFailure = 'bio_no_space';
    await _open(t, s);
    await _tap(t, _bio);
    await _tap(t, _story);
    expect(
      t.widget<NavoGlassButton>(_confirm).label,
      AppStrings.t(AppStringKeys.communityPassportStoryPublish),
    );
    await _tap(t, _confirm);
    expect(s.stories, 1);
    expect(s.bios, 0);
    expect(s.audience, CommunityBadgeStoryPrivacy.contacts);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
  });
  testWidgets(
    'changed bio requires a new preview without reposting the story',
    (t) async {
      final s = _Session()..writeFailure = 'bio_changed';
      await _open(t, s);
      await _tap(t, _story);
      await _tap(t, _bio);
      await _tap(t, _confirm);
      expect(find.text(AppStrings.t('badgeWearBioChanged')), findsOneWidget);
      expect(t.widget<NavoGlassButton>(_confirm).onPressed, isNull);
      s.writeFailure = null;
      s.signature = 'Updated · ${_claim.proofUrl}';
      await _tap(t, find.text(AppStrings.t('mediaTaskRetry')));
      expect(find.text(s.signature!), findsOneWidget);
      expect(s.bios, 1);
      await _tap(t, _confirm);
      expect(s.bios, 2);
      expect(s.stories, 1);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    },
  );
  testWidgets('an existing signature link needs no new write', (t) async {
    final s = _Session()..signature = null;
    await _open(t, s);
    await _tap(t, _bio);
    expect(find.text(AppStrings.t('badgeBioPublished')), findsOneWidget);
    expect(_confirm, findsNothing);
    await _tap(t, _skip);
    expect(s.stories + s.bios, 0);
  });
  test(
    'a changed Telegram identity is rejected before story publication',
    () async {
      final calls = <String>[];
      final td = TdClient.forTesting(
        clients: {0: 101},
        query: (request, _) async {
          calls.add(request['@type'] as String);
          return {'id': 43};
        },
      );
      await expectLater(
        CommunityBadgeTelegramActions.publishCommunityBadgeStory(
          pngBytes: Uint8List.fromList([1]),
          caption: '',
          privacy: CommunityBadgeStoryPrivacy.contacts,
          slot: 0,
          clientId: 101,
          client: td,
          expectedUserId: 42,
        ),
        throwsA(
          isA<CommunityPassportException>().having(
            (e) => e.code,
            'code',
            'account_changed',
          ),
        ),
      );
      expect(calls, ['getMe']);
    },
  );
  testWidgets(
    'starts private, remembers toggles per user, skipping never sends',
    (t) async {
      final a = _Session();
      await _open(t, a);
      expect(_confirm, findsNothing);
      expect(a.reads, 0);
      await _tap(t, _story);
      await _tap(t, _bio);
      expect(find.text(a.signature!), findsOneWidget);
      await _tap(t, _skip);
      await _open(t, _Session(43));
      expect(_confirm, findsNothing);
      await _tap(t, _skip);
      await _open(t, a);
      expect(t.widget<NavoGlassSwitchTile>(_story).value, isTrue);
      expect(t.widget<NavoGlassSwitchTile>(_bio).value, isTrue);
      await _tap(t, _bio);
      await _tap(t, _skip);
      await _open(t, a);
      expect(t.widget<NavoGlassSwitchTile>(_bio).value, isFalse);
      expect(a.stories + a.bios, 0);
    },
  );
  testWidgets(
    'one explicit confirmation, then retries only the failed destination',
    (t) async {
      final s = _Session()..storyFailure = 'story_weekly_limit';
      await CommunityBadgeTelegramActions.saveStoryPrivacy(
        s.userId,
        CommunityBadgeStoryPrivacy.closeFriends,
      );
      await _open(t, s);
      await _tap(t, _story);
      await _tap(t, _bio);
      await t.enterText(find.byType(TextField), 'Personal caption');
      await _tap(t, _confirm);
      expect(s.caption, 'Personal caption');
      expect(s.audience, CommunityBadgeStoryPrivacy.closeFriends);
      expect(s.bios, 1);
      expect(find.text(AppStrings.t('badgeBioPublished')), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.communityPassportStoryLimit)),
        findsOneWidget,
      );
      s.storyFailure = null;
      await _tap(t, _confirm);
      expect(s.stories, 2);
      expect(s.bios, 1);
      expect(find.byType(BadgeWearShareSheet), findsNothing);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    },
  );
  testWidgets('in-flight and pending stories cannot be duplicated', (t) async {
    final s = _Session()
      ..storyFailure = 'story_pending'
      ..wait = Completer<void>();
    await _open(t, s);
    await _tap(t, _story);
    await _tap(t, _confirm);
    expect(t.widget<NavoGlassButton>(_confirm).onPressed, isNull);
    s.wait!.complete();
    await t.pumpAndSettle();
    expect(_confirm, findsNothing);
    expect(
      find.text(AppStrings.t(AppStringKeys.communityPassportStoryPending)),
      findsOneWidget,
    );
    await _tap(t, _bio);
    await _tap(t, _confirm);
    expect(s.bios, 1);
    expect(s.stories, 1);
  });
  testWidgets(
    'no space or stale account never overwrites an existing signature',
    (t) async {
      final s = _Session()..bioFailure = 'bio_no_space';
      await _open(t, s);
      await _tap(t, _bio);
      expect(find.text(AppStrings.t('badgeBioNoSpace')), findsOneWidget);
      expect(_confirm, findsNothing);
      await _tap(t, _bio);
      s.bioFailure = null;
      await _tap(t, _bio);
      s.current = false;
      await _tap(t, _confirm);
      expect(s.bios, 0);
    },
  );
  for (final size in [
    const Size(320, 568),
    const Size(740, 360),
    const Size(1024, 768),
  ]) {
    testWidgets('both previews fit $size at large text', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      final s = _Session();
      await _open(t, s, scale: 1.4);
      await _tap(t, _story);
      await _tap(t, _bio);
      await _tap(t, _skip);
      expect(t.takeException(), isNull);
      expect(s.stories + s.bios, 0);
    });
  }
  test(
    'bio changes between inline preview and consent prevent writing',
    () async {
      var original = 'before';
      int writes = 0;
      final td = TdClient.forTesting(
        clients: {1: 101},
        query: (request, _) async {
          switch (request['@type']) {
            case 'getMe':
              return {'id': 42};
            case 'getOption':
              return {'value': 140};
            case 'getUserFullInfo':
              return {
                '@type': 'userFullInfo',
                'bio': {'text': original},
              };
            case 'setBio':
              writes++;
              return {'@type': 'ok'};
            default:
              fail('unexpected request');
          }
        },
      );
      td.activateForTesting(1);
      final preview =
          await CommunityBadgeTelegramActions.previewCommunityBadgeBio(
            claim: _claim,
            userId: 42,
            slot: 1,
            clientId: 101,
            client: td,
          );
      original = 'after';
      await expectLater(
        CommunityBadgeTelegramActions.appendCommunityBadgeToBio(
          claim: _claim,
          userId: 42,
          slot: 1,
          clientId: 101,
          client: td,
          expectedBio: preview.updated,
        ),
        throwsA(
          isA<CommunityPassportException>().having(
            (e) => e.code,
            'code',
            'bio_changed',
          ),
        ),
      );
      expect(writes, 0);
    },
  );
}
