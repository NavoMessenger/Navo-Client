import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/resource/owner_session_store.dart';
import 'package:navo/resource/resource_api.dart';

class _LocalHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('wallet launch only accepts a configured HTTPS origin or loopback', () {
    for (final bad in [
      '',
      'https://a.example/?wallet=1',
      'http://a.example',
      'https://a.example/path',
      'https://a.example/#body',
      'https://user@a.example',
      'javascript://a.example',
    ]) {
      expect(parseBadgeTestnetOrigin(bad), isNull);
    }
    expect(parseBadgeTestnetOrigin('http://127.0.0.1:9078')?.port, 9078);
    expect(parseBadgeTestnetOrigin('https://a.example/')?.host, 'a.example');
  });

  test('normal links stay public and pending issuance is unavailable', () {
    final regular = CommunityBadgeCampaign.fromJson({
      'public_token': 'token',
      'supply': 10,
      'status': 'active',
    });
    expect(regular.isAvailable, isTrue);
    expect(regular.tonTestnet, isFalse);
    expect(regular.claimUrl, 'https://www.navo.im/pass.html?token=token');
    final pending = CommunityBadgeCampaign.fromJson({
      'ton_testnet': true,
      'status': 'paused',
      'supply': 10,
    });
    expect(pending.awaitingTestnetIssue, isTrue);
    expect(pending.isAvailable, isFalse);
    expect(
      CommunityBadgeCampaign.fromJson({
        'ton_testnet': true,
        'ton_collection': 'series',
      }).awaitingTestnetIssue,
      isFalse,
    );
  });

  testWidgets(
    'wallet actions require a flagged campaign and configured build',
    (tester) async {
      for (final enabled in [false, true]) {
        final claim = CommunityBadgeClaim.fromJson({
          'public_token': 'proof',
          'nft_state': 'available',
          'campaign': {
            'ton_testnet': enabled,
            if (enabled) 'ton_collection': 'series',
          },
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: BadgeTestnetButton(claim: claim)),
          ),
        );
        expect(
          find.byIcon(Icons.auto_awesome_outlined),
          enabled && badgeTestnetOrigin != null ? findsOneWidget : findsNothing,
        );
        expect(Uri.parse(claim.proofUrl).fragment, isEmpty);
      }
    },
  );

  testWidgets(
    'original editions keep their public URL and independent lifecycle',
    (tester) async {
      for (final status in ['active', 'closed', 'paused']) {
        for (final phase in ['ordinary', 'pending', 'enabled']) {
          final enabled = phase == 'enabled';
          final b = CommunityBadgeCampaign.fromJson({
            'id': 'legacy',
            'public_token': 'original',
            'status': status,
            'supply': 10,
            'claimed_count': 10,
            'expires_at': '2020-01-01',
            if (phase != 'ordinary') 'ton_existing': true,
            if (enabled) 'ton_testnet': true,
            if (enabled) 'ton_collection': 'series',
          });
          expect(b.claimUrl, 'https://www.navo.im/pass.html?token=original');
          expect(b.isAvailable, isFalse);
          expect(b.awaitingTestnetIssue, isFalse);
          expect(b.pendingNftActivation, phase == 'pending');
          var activated = false;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: BadgeNftActivationButton(
                  campaign: b,
                  onPressed: () => activated = true,
                ),
              ),
            ),
          );
          final icon = find.byIcon(Icons.account_balance_wallet_outlined);
          if (badgeTestnetOrigin != null && !enabled) {
            await tester.tap(icon);
            expect(activated, isTrue);
          } else {
            expect(icon, findsNothing);
          }
        }
      }
    },
  );

  // Started by backend/ton-badge-testnet/flow.mjs. Feed the exact client
  // request to the real Edge handler against the temporary Postgres cluster.
  const port = int.fromEnvironment('NAVO_TEST_FLOW_PORT');
  if (port > 0) {
    test(
      'badge center hands off the private action to the isolated browser',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          const base = 'http://127.0.0.1:$port';
          final setup =
              jsonDecode((await http.get(Uri.parse('$base/setup'))).body)
                  as Map;
          final issuer = setup['token'] == null;
          final id = issuer ? 123 : 456;
          ResourceApi.configure(baseUrl: base, anonKey: 'test');
          FlutterSecureStorage.setMockInitialValues({});
          await OwnerSessionStore.save(
            id,
            'test-$id',
            '',
            DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          );
          late final String token;
          final existing = setup['existing'] as String?;
          if (existing != null) {
            final b = await CommunityPassportApi.preview(existing);
            expect(b.isAvailable, isFalse);
            expect(b.tonTestnet, isFalse);
            expect(b.claimedCount, 10);
            token = b.publicToken;
          } else if (issuer) {
            final b = await CommunityPassportApi.issueStudioDraft(
              requestId: setup['request'] as String,
              draftRevision: 0,
              ownerTgUserId: id,
              badgeTitle: 'Navo Testnet',
              tagline: '',
              supply: 100,
              chooseStyle: true,
              styles: const [
                {'qty': 50},
                {'qty': 50},
              ],
              theme: CommunityBadgeTheme.presets.first,
              purpose: CommunityBadgePurpose.event,
              seriesSourceId: '00000000-0000-4000-8000-000000000001',
              tonTestnet: true,
            );
            expect(b.awaitingTestnetIssue, isTrue);
            final page = await CommunityPassportApi.centerPage(
              id,
              state: 'paused',
            );
            expect(
              page.campaigns.any(
                (entry) => entry.id == b.id && entry.tonTestnet,
              ),
              isTrue,
            );
            token = b.publicToken;
            expect(Uri.parse(b.claimUrl).origin, badgeTestnetOrigin!.origin);
          } else {
            final b = await CommunityPassportApi.preview(
              setup['token'] as String,
            );
            expect(b.isAvailable && b.tonTestnet, isTrue);
            final claim = await CommunityPassportApi.claim(
              token: b.publicToken,
              tgUserId: id,
              tonTestnet: b.tonTestnet,
              styleIndex: 1,
            );
            expect(claim.serialNumber, 1);
            expect(claim.campaign.styleIndex, 1);
            expect(claim.campaign.artworkUrl, b.styles[1].url);
            expect(
              Uri.parse(claim.proofUrl).origin,
              badgeTestnetOrigin!.origin,
            );
            expect(claim.campaign.tonPriceNano, 100000000);
            token = claim.publicToken;
          }
          final url = await CommunityPassportApi.testnetLaunch(
            token: token,
            userId: id,
            issue: issuer,
            priceNano: issuer ? (existing == null ? 100000000 : 0) : null,
            existingChatId: existing != null ? 0 : null,
          );
          expect(url.queryParameters, {issuer ? 'token' : 'claim': token});
          expect(url.fragment.startsWith('ton='), isTrue);
          expect(
            (await http.post(
              Uri.parse('$base/open'),
              body: url.toString(),
            )).statusCode,
            200,
          );
        }, _LocalHttp());
      },
    );
  }
}
