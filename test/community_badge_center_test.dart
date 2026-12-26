import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Accounts extends ChangeNotifier implements AccountStore {
  @override
  int get activeSlot => 10;
  @override
  List<AccountSummary> get summaries => [
    AccountSummary(slot: 10, userId: 100, name: 'Alice', phone: ''),
    AccountSummary(slot: 20, userId: 200, name: 'Bao', phone: ''),
  ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session extends Fake implements BadgeAccount {
  _Session(this.summary);
  final AccountSummary summary;
  @override
  int get slot => summary.slot;
  @override
  String get name => summary.name;
  @override
  int get userId => summary.userId;
  @override
  int get client => slot + 1;
  @override
  bool valid = true;
  @override
  void close() {
    valid = false;
  }

  @override
  Future<void> verify() async {}
  final response = Completer<BadgeCenterPage>();
  @override
  Future<BadgeCenterPage> page({
    int? chat,
    required String state,
    String? cursor,
  }) => response.future;
}

BadgeCenterPage _page(String title) => BadgeCenterPage.fromJson({
  'data': [
    {
      'badge_title': title,
      'id': 'one',
      'chat_id': -123,
      'supply': 10,
      'chat_title': 'My Club',
      'status': 'active',
    },
  ],
  'chats': [
    {'chat_id': -123, 'chat_title': 'My Club'},
  ],
  'drafts': [],
});

void main() {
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
      'center ignores delayed A response after switching to B, width $width',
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
        expect(sessions.single.userId, 100);
        await tester.tap(find.text('Alice'));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(
          find.widgetWithText(CheckedPopupMenuItem<AccountSummary>, 'Bao'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();
        expect(accounts.activeSlot, 10);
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
