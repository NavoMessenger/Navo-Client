import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/community_badge_collection_tile.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Accounts extends ChangeNotifier implements AccountStore {
  int unread = 0;
  void receiveMessage() {
    unread++;
    notifyListeners();
  }

  @override
  int activeSlot = 10;
  @override
  AccountSummary? get activeSummary =>
      summaries.where((s) => s.slot == activeSlot).firstOrNull;
  void activate(int slot) {
    activeSlot = slot;
    notifyListeners();
  }

  @override
  List<AccountSummary> get summaries => [
    AccountSummary(
      slot: 10,
      userId: 100,
      name: 'Alice',
      phone: '',
      unreadMessageCount: unread,
    ),
    AccountSummary(slot: 20, userId: 200, name: 'Bao', phone: ''),
  ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session extends BadgeAccount {
  _Session(super.account);
  int claimRequests = 0;
  List<CommunityBadgeClaim> collection = [];

  @override
  Future<List<CommunityBadgeClaim>> readClaims() async {
    claimRequests++;
    return collection;
  }

  @override
  int get client => slot + 1;
  @override
  bool valid = true;
  @override
  void close() {
    valid = false;
    super.close();
  }

  @override
  Future<void> verify() async {}
  int wearRequests = 0, ownerChecks = 0;
  final pages = <(int?, String, String?)>[];
  Completer<BadgeCenterPage> response = Completer<BadgeCenterPage>();
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> body) async {
    expect(body['@type'], 'getMe');
    return {'id': userId};
  }

  @override
  Future<void> requireOwner(int chatId) async {
    ownerChecks++;
  }

  @override
  Future<List<CommunityBadgeWearSlot>> wearSlots() async {
    wearRequests++;
    return [];
  }

  @override
  Future<BadgeCenterPage> page({
    int? chat,
    required String state,
    String? cursor,
  }) {
    pages.add((chat, state, cursor));
    return response.future;
  }
}

BadgeCenterPage _page(String title, {String? cursor, bool expiring = false}) =>
    BadgeCenterPage.fromJson({
      'next_cursor': cursor,
      'server_time': '2026-12-01T00:00:00Z',
      'data': [
        {
          'badge_title': title,
          'id': 'one',
          'chat_id': -123,
          'supply': 10,
          'chat_title': 'My Club',
          'status': 'active',
          if (expiring) 'expires_at': '2026-12-01T00:00:02Z',
        },
      ],
      'chats': [
        {'chat_id': -123, 'chat_title': 'My Club'},
      ],
      'drafts': [],
    });

Future<(_Accounts, _Session)> _mount(
  WidgetTester tester,
  BadgeCenterPage page, {
  bool showReceived = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);
  final accounts = _Accounts();
  addTearDown(accounts.dispose);
  final session = _Session(accounts.summaries.first)..response.complete(page);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ],
      child: MaterialApp(
        home: BadgeCenterView(
          showReceived: showReceived,
          accountFactory: (_) => session,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return (accounts, session);
}

PopupMenuButton<T> _menu<T>(WidgetTester tester) =>
    tester.widget<PopupMenuButton<T>>(find.byType(PopupMenuButton<T>));

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.tap(
    find.text(
      name == 'badgeReceived' && badgeTestnetOrigin != null
          ? badgeTonText('我的徽章', 'My badges')
          : AppStrings.t(name),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets(
    'notification opens received without loading issuer tools first',
    (tester) async {
      final (_, session) = await _mount(
        tester,
        _page('Original'),
        showReceived: true,
      );
      expect(session.claimRequests, 1);
      expect(session.pages, isEmpty);
      expect(find.byType(CommunityPassportView), findsOneWidget);
      await _tab(tester, 'badgeIssued');
      expect(find.text('Original'), findsOneWidget);
      expect(session.pages, hasLength(1));
      await _tab(tester, 'badgeReceived');
      expect(session.claimRequests, 1);
    },
  );
  testWidgets(
    'unread changes and complete-list filters reuse the active account page',
    (tester) async {
      final (accounts, session) = await _mount(tester, _page('Original'));
      final menu = _menu<int>(tester);
      accounts.receiveMessage();
      await tester.pump();
      expect(_menu<int>(tester), same(menu));
      expect(find.byType(PopupMenuButton<AccountSummary>), findsNothing);
      expect(session.valid, isTrue);
      _menu<int>(tester).onSelected!(0);
      _menu<String>(tester).onSelected!('all');
      await tester.pump();
      _menu<String>(tester).onSelected!('paused');
      await tester.pump();
      expect(find.text('Original'), findsNothing);
      _menu<int>(tester).onSelected!(-123);
      _menu<String>(tester).onSelected!('active');
      await tester.pump();
      expect(find.text('Original'), findsOneWidget);
      expect(session.pages, [(null, 'all', null)]);
      expect(session.claimRequests, 0);
    },
  );

  testWidgets(
    'collection loads lazily, survives tab changes and permits manual refresh when empty',
    (tester) async {
      final (_, session) = await _mount(tester, _page('Original'));
      for (var i = 0; i < 3; i++) {
        await _tab(tester, 'badgeReceived');
        expect(find.byType(CommunityPassportView), findsOneWidget);
        await _tab(tester, 'badgeIssued');
        expect(find.text('Original'), findsOneWidget);
      }
      expect(session.pages, hasLength(1));
      expect(session.claimRequests, 1);
      expect(session.wearRequests, 0);
      await _tab(tester, 'badgeReceived');
      session.collection = [
        CommunityBadgeClaim.fromJson({'id': 'claim', 'badge_title': 'Reward'}),
      ];
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh;
      await Future.wait([refresh(), refresh()]);
      await tester.pump();
      expect(session.claimRequests, 2);
      expect(session.wearRequests, 1);
      await _tab(tester, 'badgeIssued');
      await _tab(tester, 'badgeReceived');
      expect(session.claimRequests, 2);
    },
  );

  testWidgets('issued scroll position survives switching tabs', (tester) async {
    final (_, session) = await _mount(
      tester,
      BadgeCenterPage.fromJson({
        'data': [
          for (var i = 0; i < 24; i++)
            {
              'id': 'badge-$i',
              'badge_title': 'Badge $i',
              'chat_id': -123,
              'supply': 10,
              'status': 'active',
            },
        ],
      }),
    );
    final scroll = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(scroll).position;
    position.jumpTo(500);
    await tester.pump();
    await _tab(tester, 'badgeReceived');
    await _tab(tester, 'badgeIssued');
    expect(tester.state<ScrollableState>(scroll).position.pixels, 500);
    expect(session.pages, hasLength(1));
  });

  testWidgets(
    'received details reuse this account’s collection only for display',
    (tester) async {
      final (_, session) = await _mount(tester, _page('Original'));
      session.collection = [
        CommunityBadgeClaim.fromJson({'id': 'mine', 'badge_title': 'Reward'}),
      ];
      await _tab(tester, 'badgeReceived');
      final tile = tester.widget<ProfileBadgeCollectionTile>(
        find.byType(ProfileBadgeCollectionTile),
      );
      tile.onOpen();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(CommunityBadgeShareView), findsOneWidget);
      expect(session.claimRequests, 1);
      await Future.wait([session.claims(), session.claims(forDisplay: true)]);
      expect(session.claimRequests, 2);
      session.close();
      await expectLater(
        session.claims(forDisplay: true),
        throwsA(isA<CommunityPassportException>()),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'concurrent refreshes share a request and retain existing cards on failure',
    (tester) async {
      final (_, session) = await _mount(tester, _page('Original'));
      session.response = Completer();
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh;
      final first = refresh();
      final second = refresh();
      await tester.pump();
      expect(find.text('Original'), findsOneWidget);
      expect(session.pages, hasLength(2));
      session.response.completeError(StateError('offline'));
      await Future.wait([first, second]);
      await tester.pump();
      expect(find.text('Original'), findsOneWidget);
      session.response = Completer()..complete(_page('Updated'));
      await refresh();
      await tester.pump();
      expect(find.text('Updated'), findsOneWidget);
      expect(session.pages, hasLength(3));
    },
  );

  testWidgets(
    'incomplete lists use remote filters and reject an out-of-order response',
    (tester) async {
      final (_, session) = await _mount(
        tester,
        _page('Original', cursor: 'more'),
      );
      final latePage = session.response = Completer();
      _menu<String>(tester).onSelected!('paused');
      await tester.pump();
      session.response = Completer()..complete(_page('Latest'));
      _menu<String>(tester).onSelected!('active');
      await tester.pump();
      latePage.complete(_page('Old'));
      await tester.pump();
      expect(session.pages, [
        (null, 'all', null),
        (null, 'paused', null),
        (null, 'active', null),
      ]);
      expect(find.text('Latest'), findsOneWidget);
    },
  );

  testWidgets(
    'pending NFT stays in the issued tab without refreshing ordinary cards',
    (tester) async {
      final (_, session) = await _mount(
        tester,
        BadgeCenterPage.fromJson({
          'data': [
            {
              'id': 'nft',
              'badge_title': 'Test release',
              'chat_id': -123,
              'supply': 10,
              'status': 'paused',
              'ton_testnet': true,
            },
            {
              'id': 'normal',
              'badge_title': 'Ordinary release',
              'chat_id': -123,
              'supply': 10,
              'status': 'active',
            },
          ],
        }),
      );
      expect(find.text('Ordinary release'), findsOneWidget);
      expect(find.textContaining('TON '), findsOneWidget);
      _menu<String>(tester).onSelected!('paused');
      await tester.pump();
      expect(find.text('Ordinary release'), findsNothing);
      expect(find.text('Test release'), findsOneWidget);
      expect(session.pages, hasLength(1));
    },
  );

  testWidgets('expiry leaves pagination intact without a network refresh', (
    tester,
  ) async {
    final (_, session) = await _mount(
      tester,
      _page('Original', cursor: 'second', expiring: true),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(session.pages, hasLength(1));
    session.response = Completer()..complete(_page('More'));
    await tester.tap(find.text(AppStrings.t('badgeCatalogMore')));
    await tester.pump();
    await tester.pump();
    expect(session.pages.last, (null, 'all', 'second'));
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'closing an issued badge without changes does not reload the list',
    (tester) async {
      final (_, session) = await _mount(tester, _page('Original'));
      await tester.tap(find.text('Original'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(session.ownerChecks, 1);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      expect(nav.canPop(), isTrue);
      nav.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(session.pages, hasLength(1));
      expect(find.text('Original'), findsOneWidget);
    },
  );

  test(
    'scan passes non-owner pages, excludes admins and includes archived owners only once',
    () async {
      final reads = <int, int>{};
      final results = <BadgeCommunity>[];
      Future<Map<String, dynamic>> read(Map<String, dynamic> body) async {
        final archive =
            (body['chat_list'] as Map?)?['@type'] == 'chatListArchive';
        switch (body['@type']) {
          case 'loadChats':
            throw TdError({'code': 404});
          case 'getChats':
            return {
              'chat_ids': archive
                  ? [65, 66, 67, 68, 69]
                  : List.generate(
                      65,
                      (i) => i + 1,
                    ).take(body['limit'] as int).toList(),
            };
          case 'getChat':
            final id = body['chat_id'] as int;
            reads[id] = (reads[id] ?? 0) + 1;
            return {
              'title': 'Chat $id',
              'type': id == 67
                  ? {'@type': 'chatTypeBasicGroup', 'basic_group_id': id}
                  : {
                      '@type': 'chatTypeSupergroup',
                      'supergroup_id': id,
                      'is_channel': id == 65,
                    },
            };
          case 'getSupergroup':
          case 'getBasicGroup':
            final id = (body['supergroup_id'] ?? body['basic_group_id']) as int;
            return {
              'status': {
                '@type': id >= 65 && id != 66 && id != 69
                    ? 'chatMemberStatusCreator'
                    : 'chatMemberStatusAdministrator',
              },
              'is_direct_messages_group': id == 68,
              'usernames': {
                'active_usernames': ['ArchiveClub'],
              },
            };
          default:
            throw StateError('unexpected method');
        }
      }

      await scanBadgeCommunities(
        read,
        current: () => true,
        append: results.addAll,
      );
      expect(results.map((c) => c.id), unorderedEquals([65, 67]));
      expect(reads.values.every((count) => count == 1), isTrue);
      expect(
        results.singleWhere((c) => c.channel).matches('@archive', true),
        isTrue,
      );
      expect(
        results.singleWhere((c) => !c.channel).matches('chat 67', false),
        isTrue,
      );
      expect(
        results.singleWhere((c) => !c.channel).matches('chat', true),
        isFalse,
      );
    },
  );
  test('failed scan cannot silently become an empty owner list', () async {
    await expectLater(
      scanBadgeCommunities(
        (_) async => throw StateError('offline'),
        current: () => true,
        append: (_) => fail('unexpected'),
      ),
      throwsA(isA<CommunityPassportException>()),
    );
  });
  test(
    'first-page filters and draft summaries are independent of paged results',
    () {
      final data = BadgeCenterPage.fromJson({
        'data': [],
        'next_cursor': 'cursor',
        'chats': [
          {'chat_id': -1, 'chat_title': 'Other'},
        ],
        'drafts': [
          {'chat_id': -2, 'updated_at': '2026-12-01T00:00:00Z'},
        ],
      });
      expect(data.cursor, 'cursor');
      expect(data.chats[-1], 'Other');
      expect(data.drafts[-2]!.toUtc(), DateTime.utc(2026, 12));
      expect(BadgeCenterPage.fromJson({'data': []}).chats, isEmpty);
    },
  );
  for (final width in [320.0, 360.0, 960.0]) {
    testWidgets(
      'center ignores delayed A response after global switch to B, width $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        addTearDown(theme.dispose);
        final accounts = _Accounts();
        addTearDown(accounts.dispose);
        final sessions = <_Session>[];
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: theme),
              ChangeNotifierProvider<AccountStore>.value(value: accounts),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(width == 320 ? 1.5 : 1),
                ),
                child: child!,
              ),
              home: BadgeCenterView(
                accountFactory: (a) {
                  final session = _Session(a);
                  sessions.add(session);
                  return session;
                },
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text(AppStrings.t('badgeCenter')), findsOneWidget);
        expect(
          find.text(badgeTonText('收益中心', 'Earnings')),
          badgeTestnetOrigin == null ? findsNothing : findsOneWidget,
        );
        expect(sessions.single.userId, 100);
        expect(find.byType(PopupMenuButton<AccountSummary>), findsNothing);
        expect(find.text('Alice'), findsNothing);
        expect(find.text('Bao'), findsNothing);
        accounts.activate(20);
        await tester.pump();
        await tester.pump();
        expect(accounts.activeSlot, 20);
        expect(sessions.first.valid, isFalse);
        expect(sessions.last.userId, 200);
        expect(badgeAccountCurrent(sessions.last, 20, 21), isTrue);
        expect(badgeAccountCurrent(sessions.last, 10, 11), isFalse);
        sessions.last.response.complete(_page('B edition'));
        await tester.pump();
        await tester.pump();
        sessions.first.response.complete(_page('A edition'));
        await tester.pump();
        await tester.pump();
        expect(tester.getSize(find.byType(ListView)).height, greaterThan(185));
        expect(find.text('B edition'), findsOneWidget);
        expect(find.text('A edition'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
