import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/badge_journey_painter.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/community_badge_collection_tile.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/l10n/app_localizations.dart';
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
  final inventory = Completer<Map<String, dynamic>>();
  @override
  Future<Map<String, dynamic>> marketInventory(Map<String, dynamic> fields) =>
      inventory.future;

  final portalCalls = <(String, Map<String, Object?>)>[];
  final portalData = Completer<Map<String, dynamic>>();
  bool listingFailed = false;
  @override
  Future<Map<String, dynamic>> portal(
    String operation, [
    Map<String, Object?> fields = const {},
  ]) async {
    portalCalls.add((operation, fields));
    if (operation == 'mine') return portalData.future;
    if (listingFailed) throw const CommunityPassportException('offline');
    return {'ok': true};
  }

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
  int wearRequests = 0;
  final pages = <(int?, String, String?)>[];
  Completer<BadgeCenterPage> response = Completer<BadgeCenterPage>();
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> body) async {
    expect(body['@type'], 'getMe');
    return {'id': userId};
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
  bool reduced = false,
  double scale = 1,
  Map<String, Object> prefValues = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefValues);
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
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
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
    'Discover management identifies same-name badges and only changes the intended listing on success',
    (tester) async {
      final old = Intl.defaultLocale;
      Intl.defaultLocale = 'zh_CN';
      addTearDown(() => Intl.defaultLocale = old);
      await tester.binding.setSurfaceSize(const Size(375, 812));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (_, session) = await _mount(tester, _page('Series'));
      final manage = find.text('管理上架');
      await tester.ensureVisible(manage);
      await tester.pump();
      await tester.tap(manage);
      await tester.tap(manage);
      expect(session.portalCalls, hasLength(1));
      session.portalData.complete({
        'issued': [
          for (final token in [
            'abc123-0',
            'def456-1',
            'hidden',
            'testnet',
            'blocked',
          ])
            {
              'badge_title': '同名徽章',
              'public_token': token,
              'distribution': token == 'hidden' ? 'targeted' : 'public',
              'ton_testnet': token == 'testnet',
              'blocked': token == 'blocked',
              'listed': token == 'abc123-0',
            },
        ],
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('同名徽章'), findsNWidgets(2));
      expect(find.text('ID ABC123 · 已上架'), findsOneWidget);
      final second = find.text('ID DEF456 · 未上架');
      expect(second, findsOneWidget);
      session.listingFailed = true;
      await tester.tap(second);
      await tester.pump();
      expect(second, findsOneWidget);
      expect(session.portalCalls.last.$1, 'list');
      expect(session.portalCalls.last.$2, {
        'token': 'def456-1',
        'listed': true,
      });
      session.listingFailed = false;
      await tester.tap(second);
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('ID DEF456 · 已上架'), findsOneWidget);
      expect(find.text('ID ABC123 · 已上架'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('changing tabs discards a pending listing sheet', (tester) async {
    final (_, session) = await _mount(tester, _page('Series'));
    final manage = find.text(badgeTonText('管理上架', 'Listings'));
    await tester.ensureVisible(manage);
    await tester.pump();
    await tester.tap(manage);
    await _tab(tester, 'badgeReceived');
    session.portalData.complete({'issued': [], 'items': []});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(session.portalCalls, hasLength(1));
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  if (!badgeMarketEnabled) {
    testWidgets('disabled market hides both the browse and sell routes', (
      tester,
    ) async {
      await _mount(tester, _page('Series'));
      expect(find.text(badgeTonText('NFT 市场', 'NFT market')), findsNothing);
      expect(find.text(badgeTonText('出售 NFT', 'Sell NFT')), findsNothing);
      await expectLater(
        CommunityPassportApi.market(1, 'browse'),
        throwsA(isA<CommunityPassportException>()),
      );
    });
  }
  if (badgeMarketEnabled) {
    for (final state in ['refund', 'inflight', 'recover']) {
      testWidgets('NFT order details · $state', (tester) async {
        await tester.binding.setSurfaceSize(const Size(375, 812));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final (_, session) = await _mount(tester, _page('Series'));
        final bought = state == 'refund';
        session.inventory.complete({
          'write': true,
          'wallet': 'Test only',
          'items': [],
          'sales': [
            {
              'title': 'Studio',
              'serial': 2,
              'series': 'Sample',
              'image': '',
              'id': 'test-order',
              'version': 1,
              'price': '100000000',
              'visibility': 'link',
              'mine': !bought,
              'bought': bought,
              'stage': bought ? 'sold' : 'prepare',
              'pending': state == 'inflight',
              'recovery': state == 'recover',
              if (bought)
                'executionRefund': {
                  'amount': '55000000',
                  'tx': 'refund-receipt',
                },
            },
          ],
        });
        final home = tester.element(
          find.text(badgeTonText('NFT 市场', 'NFT market')),
        );
        unawaited(
          Navigator.of(home).push<void>(
            MaterialPageRoute(builder: (_) => badgeMarketTestView(session)),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.byKey(const ValueKey('market-tab-2')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.textContaining('Studio').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        if (bought) {
          expect(find.textContaining('0.055 TON'), findsOneWidget);
          expect(find.text('refund-receipt'), findsOneWidget);
        } else {
          expect(
            find.text(badgeTonText('继续挂牌', 'Resume listing')),
            findsNothing,
          );
          expect(
            find.text(badgeTonText('放弃草稿', 'Discard draft')),
            findsNothing,
          );
          expect(
            find.text(badgeTonText('取回 NFT', 'Recover NFT')),
            state == 'recover' ? findsOneWidget : findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
    for (final failed in [true, false]) {
      testWidgets(
        'market keeps Sell visible while loading and after ${failed ? "error" : "inventory"}',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(375, 812));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final (_, session) = await _mount(tester, _page('Series'));
          expect(find.text(badgeTonText('出售 NFT', 'Sell NFT')), findsOneWidget);
          // The real app owns GoRouter. Keep the fixture inside its own Navigator.
          final home = tester.element(
            find.text(badgeTonText('NFT 市场', 'NFT market')),
          );
          unawaited(
            Navigator.of(home).push<void>(
              MaterialPageRoute(builder: (_) => badgeMarketTestView(session)),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          final sell = find.byKey(const ValueKey('market-tab-1'));
          expect(sell, findsOneWidget);
          await tester.tap(sell);
          await tester.pump(const Duration(milliseconds: 300));
          if (failed) {
            session.inventory.completeError(
              const CommunityPassportException('identity_required'),
            );
          } else {
            session.inventory.complete({
              'write': true,
              'wallet': 'Test only',
              'sales': [],
              'items': [
                {
                  'title': 'Studio',
                  'serial': 2,
                  'series': 'Sample',
                  'image': '',
                  'claim': 'demo',
                  'private': true,
                },
              ],
            });
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(sell, findsOneWidget);
          if (failed) {
            expect(
              find.text(badgeTonText('重新验证账号', 'Verify account')),
              findsOneWidget,
            );
          } else {
            final item = find.textContaining('Studio');
            expect(item, findsOneWidget);
            await tester.tap(item);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            expect(
              find.text(badgeTonText('一口价', 'Fixed price')),
              findsOneWidget,
            );
            await tester.enterText(find.byType(TextField).first, '0.1');
            await tester.pump();
            expect(find.textContaining('0.095 TON'), findsOneWidget);
            expect(find.textContaining('0.0025 TON'), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  testWidgets(
    'resume refreshes visible issuance and invalidates the other collection',
    (tester) async {
      final (_, session) = await _mount(tester, _page('Old title'));
      await _tab(tester, 'badgeReceived');
      await _tab(tester, 'badgeIssued');
      expect(
        find.byKey(const ValueKey('badge-issued-nft-filter')),
        findsNothing,
      );
      expect(find.text(AppStrings.t('badgeAll')), findsOneWidget);
      session.response = Completer()..complete(_page('Issued via web'));
      expect(session.claimRequests, 1);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(seconds: 65));
      expect(session.pages, hasLength(1));
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      await tester.pump();
      expect(session.pages, hasLength(2));
      expect(find.text('Issued via web'), findsOneWidget);
      expect(session.claimRequests, 1);
      await _tab(tester, 'badgeReceived');
      expect(session.claimRequests, 2);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(session.claimRequests, 3);
      expect(session.pages, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'shared design suggestions respect choice, stock and random assignment',
    () {
      CommunityBadgeCampaign edition(String mode) =>
          CommunityBadgeCampaign.fromJson({
            'style_mode': mode,
            'styles': [
              {'url': 'first', 'qty': 2, 'left': 0},
              {'url': 'second', 'qty': 2, 'left': 1},
            ],
          });
      final selected = edition('choice');
      expect(selected.availableDesign(1), 1);
      for (final invalid in [null, -1, 0, 2]) {
        expect(selected.availableDesign(invalid), isNull);
      }
      expect(edition('random').availableDesign(1), isNull);
    },
  );
  const example = ValueKey('badge-first-guide');
  const watch = ValueKey('badge-guide-watch');
  const art = ValueKey('badge-guide-art');
  final empty = BadgeCenterPage.fromJson({'data': []});
  testWidgets(
    'platform controls open and close one guide without refetching',
    (t) async {
      final desktop = defaultTargetPlatform != TargetPlatform.android;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = desktop
          ? const Size(1100, 670)
          : const Size(360, 720);
      addTearDown(t.view.reset);
      final (_, session) = await _mount(
        t,
        empty,
        prefValues: {'navo.badgeGuide.v1.100': true},
      );
      await t.pumpAndSettle();
      final show = find.byKey(watch);
      if (desktop) {
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: t.getCenter(show));
        await t.pumpAndSettle();
        await mouse.down(t.getCenter(show));
        await mouse.up();
        await mouse.removePointer();
      } else {
        await t.tap(show);
      }
      await t.pumpAndSettle();
      expect(find.byKey(art), findsOneWidget);
      if (desktop) {
        t.view.physicalSize = const Size(620, 390);
        await t.pumpAndSettle();
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await t.binding.handlePopRoute();
      }
      await t.pumpAndSettle();
      expect(find.byKey(art), findsNothing);
      expect(show.hitTestable(), findsOneWidget);
      expect(session.pages, hasLength(1));
      expect(t.takeException(), isNull);
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('compact guide can be read and dismissed in $locale', (
      t,
    ) async {
      final previous = Intl.defaultLocale;
      addTearDown(() => Intl.defaultLocale = previous);
      Intl.defaultLocale = locale.toLanguageTag();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.reset);
      await _mount(t, empty, scale: 1.45, reduced: true);
      await t.pumpAndSettle();
      for (final key in [
        'badgeGuideWear',
        'badgeGuideShare',
        'badgeGuideCollect',
      ]) {
        expect(find.textContaining(AppStrings.t(key)), findsOneWidget);
      }
      final fold = find.byKey(const ValueKey('badge-guide-fold'));
      await t.ensureVisible(fold);
      await t.pumpAndSettle();
      await t.tap(fold);
      await t.pumpAndSettle();
      expect(find.byKey(watch).hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('guide pauses off app and replays only on request', (t) async {
    await _mount(t, empty);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final paint = t.widget<CustomPaint>(
      find.descendant(of: find.byKey(art), matching: find.byType(CustomPaint)),
    );
    final progress = (paint.painter! as BadgeJourneyPainter).progress;
    final before = progress.value;
    expect(before, inExclusiveRange(0, 1));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump(const Duration(seconds: 9));
    expect(progress.value, before);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump();
    await t.pump(const Duration(seconds: 7));
    expect(progress.value, 1);
    final replay = find.byKey(const ValueKey('badge-guide-replay'));
    await t.ensureVisible(replay);
    await t.pumpAndSettle();
    expect(progress.value, 1);
    await t.tap(replay);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(progress.value, inExclusiveRange(0, 0.2));
    await t.pumpAndSettle();
  });
  testWidgets('first use is per account and does not reappear on refresh', (
    t,
  ) async {
    final (_, session) = await _mount(
      t,
      empty,
      prefValues: {'navo.badgeGuide.v1.100': true},
    );
    expect(find.byKey(example), findsNothing);
    expect(find.byKey(watch), findsOneWidget);
    await t.widget<RefreshIndicator>(find.byType(RefreshIndicator)).onRefresh();
    await t.pump();
    expect(find.byKey(example), findsNothing);
    expect(session.pages, hasLength(2));
    await t.pumpWidget(const SizedBox());
    await _mount(t, empty, prefValues: {'navo.badgeGuide.v1.200': true});
    await t.pump();
    expect(find.byKey(example), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('badge-guide-fold')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('badge-guide-fold')));
    await t.pump();
    expect(
      (await SharedPreferences.getInstance()).getBool('navo.badgeGuide.v1.100'),
      true,
    );
  });
  for (final size in [
    const Size(320, 568),
    const Size(740, 360),
    const Size(1024, 768),
  ]) {
    testWidgets('reduced motion keeps all instructions and creation on $size', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      await _mount(t, empty, reduced: true, scale: 1.45);
      await t.pumpAndSettle();
      expect(find.byKey(example), findsOneWidget);
      expect(find.byKey(const ValueKey('badge-guide-replay')), findsNothing);
      expect(
        find.byKey(const ValueKey('badge-center-create')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.textContaining(AppStrings.t('badgeGuideCollect')),
        findsOneWidget,
      );
      final fold = find.byKey(const ValueKey('badge-guide-fold'));
      await t.ensureVisible(fold);
      await t.pumpAndSettle();
      expect(fold.hitTestable(), findsOneWidget);
      await t.tap(fold);
      await t.pumpAndSettle();
      expect(find.byKey(watch).hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'first issue plays once, can be folded and reopened without data requests',
    (t) async {
      final (_, session) = await _mount(t, empty);
      await t.pump();
      expect(find.byKey(example), findsOneWidget);
      expect(find.byKey(const ValueKey('badge-center-create')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(seconds: 7));
      await t.pump();
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'navo.badgeGuide.v1.100',
        ),
        true,
      );
      expect(find.byKey(example), findsOneWidget);
      final fold = find.byKey(const ValueKey('badge-guide-fold'));
      await t.ensureVisible(fold);
      await t.pump();
      await t.tap(fold);
      await t.pumpAndSettle();
      expect(find.byKey(example), findsNothing);
      expect(find.byKey(watch), findsOneWidget);
      await t.tap(find.byKey(watch));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byKey(art), findsOneWidget);
      await t.ensureVisible(fold);
      await t.pump();
      await t.tap(fold);
      await t.pumpAndSettle();
      expect(find.byKey(art), findsNothing);
      expect(session.pages, hasLength(1));
      expect(session.claimRequests, 0);
    },
  );
  testWidgets(
    'hidden tabs pause the walkthrough and never mark an unseen story complete',
    (t) async {
      await _mount(t, empty);
      await t.pump();
      await _tab(t, 'badgeReceived');
      await t.pump(const Duration(seconds: 8));
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'navo.badgeGuide.v1.100',
        ),
        isNull,
      );
      await _tab(t, 'badgeIssued');
      await t.pump(const Duration(seconds: 7));
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'navo.badgeGuide.v1.100',
        ),
        true,
      );
    },
  );
  testWidgets(
    'draft-only pages prioritize the newest draft and omit the empty prompt',
    (t) async {
      await _mount(
        t,
        BadgeCenterPage.fromJson({
          'data': [],
          'drafts': [
            for (final id in [1, 2])
              {'draft_id': id, 'updated_at': '2026-12-0${id}T00:00:00Z'},
          ],
        }),
      );
      expect(find.byKey(example), findsNothing);
      expect(find.text(AppStrings.t('badgeNoIssues')), findsNothing);
      expect(
        t.getTopLeft(find.textContaining('#2')).dy,
        lessThan(t.getTopLeft(find.textContaining('#1')).dy),
      );
      expect(find.byKey(watch), findsOneWidget);
    },
  );
  testWidgets(
    'manual replay preserves the issued list and filtered empty states',
    (t) async {
      final (_, session) = await _mount(t, _page('Only active'));
      _menu<String>(t).onSelected!('paused');
      await t.pump();
      expect(find.byKey(example), findsNothing);
      expect(find.text(AppStrings.t('badgeNoMatch')), findsOneWidget);
      await t.tap(find.byKey(watch));
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      expect(find.byKey(art), findsOneWidget);
      Navigator.of(t.element(find.byKey(art))).pop();
      await t.pumpAndSettle();
      expect(find.text(AppStrings.t('badgeNoMatch')), findsOneWidget);
      expect(session.pages, hasLength(1));
    },
  );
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
      final menu = _menu<String>(tester);
      accounts.receiveMessage();
      await tester.pump();
      expect(_menu<String>(tester), same(menu));
      expect(find.byType(PopupMenuButton<int>), findsNothing);
      expect(find.byType(PopupMenuButton<AccountSummary>), findsNothing);
      expect(session.valid, isTrue);

      _menu<String>(tester).onSelected!('all');
      await tester.pump();
      _menu<String>(tester).onSelected!('paused');
      await tester.pump();
      expect(find.text('Original'), findsNothing);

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
      expect(find.text(AppStrings.t('badgePromoEdit')), findsOneWidget);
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

  test('archived drafts remain distinct for the same account', () {
    final data = BadgeCenterPage.fromJson({
      'data': [],
      'drafts': [
        for (final id in [0, 1, 2])
          {'draft_id': id, 'updated_at': '2026-12-01T00:00:00Z'},
      ],
    });
    expect(data.drafts.keys, [0, 1, 2]);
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
