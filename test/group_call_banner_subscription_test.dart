import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/group/group_call_ui.dart';
import 'package:navo/call/group/group_call_banner_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';

late GroupCallBannerDismissalStore dismissalStore;
Map<String, dynamic> info(
  int id, {
  int? unique,
  int count = 1,
  bool active = true,
  int scheduled = 0,
  bool rtmp = false,
}) => {
  'id': id,
  'unique_id': unique ?? id * 10000,
  'is_active': active,
  'participant_count': count,
  'scheduled_start_date': scheduled,
  'is_rtmp_stream': rtmp,
};
Map<String, dynamic> call(
  int id, {
  bool active = true,
  int scheduled = 0,
  int client = 10,
  int count = 1,
}) => {
  '@client_id': client,
  '@type': 'updateGroupCall',
  'group_call': info(id, active: active, scheduled: scheduled, count: count),
};
Map<String, dynamic> video(int id, {bool participants = true}) => {
  '@client_id': 10,
  '@type': 'updateChatVideoChat',
  'chat_id': 50,
  'video_chat': {'group_call_id': id, 'has_participants': participants},
};
Future<void> mount(WidgetTester tester, TdClient td, {Key? key}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Scaffold(
        body: ChatGroupCallBanner(
          key: key,
          chatId: 50,
          tdClient: td,
          dismissalStore: dismissalStore,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Finder banner() => find.byKey(const ValueKey('chat-group-call-banner'));
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    dismissalStore = GroupCallBannerDismissalStore(
      preferences: () async => prefs,
    );
  });

  testWidgets(
    'empty call ID and stale positive cached count do not show an active banner',
    (tester) async {
      var queries = 0;
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async {
          queries++;
          return r['@type'] == 'getChat'
              ? {
                  'id': 50,
                  'video_chat': {
                    'group_call_id': 88,
                    'has_participants': false,
                  },
                }
              : info(88, count: 5);
        },
      );
      await mount(tester, td);
      expect(banner(), findsNothing);
      expect(td.isGroupCallEnded(88, clientId: 10), false);
      td.applyUpdateForTesting(video(88));
      await tester.pump();
      expect(banner(), findsOneWidget);
      td.applyUpdateForTesting(video(88, participants: false));
      await tester.pump();
      expect(banner(), findsNothing);
      td.applyUpdateForTesting(call(88, count: 1));
      await tester.pump();
      expect(banner(), findsOneWidget);
      td.applyUpdateForTesting(call(88, count: 0));
      await tester.pump();
      expect(banner(), findsNothing);
      expect(queries, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('zero participants in details hides stale positive chat state', (
    tester,
  ) async {
    final td = TdClient.forTesting(
      clients: {0: 10},
      query: (r, _) async => r['@type'] == 'getChat'
          ? {
              'id': 50,
              'video_chat': {'group_call_id': 88, 'has_participants': true},
            }
          : info(88, count: 0),
    );
    await mount(tester, td);
    expect(banner(), findsNothing);
    td.applyUpdateForTesting(video(88));
    await tester.pump();
    expect(banner(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('late details never revive a call made empty during loading', (
    tester,
  ) async {
    final details = Completer<Map<String, dynamic>>();
    final td = TdClient.forTesting(
      clients: {0: 10},
      query: (r, _) async => r['@type'] == 'getChat'
          ? {
              'id': 50,
              'video_chat': {'group_call_id': 88, 'has_participants': true},
            }
          : details.future,
    );
    await mount(tester, td);
    expect(
      banner(),
      findsNothing,
    ); // Unknown identity is not painted optimistically.
    td.applyUpdateForTesting(video(88, participants: false));
    details.complete(info(88, count: 9));
    await tester.pump();
    expect(banner(), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'late scheduled details cannot override a live empty-call update',
    (tester) async {
      final result = Completer<Map<String, dynamic>>();
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async => r['@type'] == 'getChat'
            ? {
                'id': 50,
                'video_chat': {'group_call_id': 88, 'has_participants': false},
              }
            : result.future,
      );
      await mount(tester, td);
      td.applyUpdateForTesting(call(88, count: 0));
      result.complete(info(88, active: false, scheduled: 1));
      await tester.pump();
      expect(banner(), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'scheduled calls stay visible without participants, including passed start time',
    (tester) async {
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async => r['@type'] == 'getChat'
            ? {
                'id': 50,
                'video_chat': {'group_call_id': 88, 'has_participants': false},
              }
            : info(88, count: 0, active: false, scheduled: 1),
      );
      await mount(tester, td);
      expect(banner(), findsOneWidget);
      td.applyUpdateForTesting(video(0, participants: false));
      await tester.pump();
      expect(banner(), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'persisted dismissal never flashes while preferences load slowly',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(GroupCallBannerDismissalStore.key(0), [
        '50:880000',
      ]);
      final loading = Completer<SharedPreferences>();
      dismissalStore = GroupCallBannerDismissalStore(
        preferences: () => loading.future,
      );
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async => r['@type'] == 'getChat'
            ? {
                'id': 50,
                'video_chat': {'group_call_id': 88, 'has_participants': true},
              }
            : info(88),
      );
      await mount(tester, td);
      expect(banner(), findsNothing);
      loading.complete(prefs);
      await tester.pump();
      await tester.pump();
      expect(banner(), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dismissal survives restart and changed temporary client/call IDs',
    (tester) async {
      TdClient client(int clientId, int callId, int unique) =>
          TdClient.forTesting(
            clients: {0: clientId},
            query: (r, _) async => r['@type'] == 'getChat'
                ? {
                    'id': 50,
                    'video_chat': {
                      'group_call_id': callId,
                      'has_participants': true,
                    },
                  }
                : info(callId, unique: unique),
          );
      await mount(tester, client(10, 88, 9999));
      await tester.tap(
        find.byKey(const ValueKey('dismiss-chat-group-call-banner')),
      );
      await tester.pump();
      expect(banner(), findsNothing);
      await tester.pumpWidget(const SizedBox());
      // New store and transport emulate process restart: no in-memory dismissal survives.
      dismissalStore = GroupCallBannerDismissalStore();
      await mount(tester, client(456, 3, 9999));
      expect(banner(), findsNothing);
      await tester.pumpWidget(const SizedBox());
      dismissalStore = GroupCallBannerDismissalStore();
      await mount(tester, client(789, 88, 10000));
      expect(
        banner(),
        findsOneWidget,
      ); // Temporary ID reused by a different call.
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dismissal survives re-entry and stale updates; a new call shows',
    (tester) async {
      final requests = <String>[];
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async {
          requests.add(r['@type'] as String);
          return r['@type'] == 'getChat'
              ? {
                  'id': 50,
                  'video_chat': {'group_call_id': 88},
                }
              : info(r['group_call_id'] as int);
        },
      );
      await mount(tester, td);
      expect(banner(), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('dismiss-chat-group-call-banner')),
      );
      await tester.pump();
      expect(banner(), findsNothing);
      expect(td.isGroupCallEnded(88, clientId: 10), false);
      td.applyUpdateForTesting(video(88));
      td.applyUpdateForTesting(call(88));
      await tester.pump();
      expect(banner(), findsNothing);
      await mount(tester, td, key: const ValueKey('reopened-dismissed'));
      expect(banner(), findsNothing);
      expect(requests, ['getChat', 'getGroupCall']);
      td.applyUpdateForTesting(video(89));
      await tester.pump();
      expect(banner(), findsOneWidget);
      expect(requests, ['getChat', 'getGroupCall', 'getGroupCall']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('dismissal is shared by mounted instances of the same banner', (
    tester,
  ) async {
    final td = TdClient.forTesting(
      clients: {0: 10},
      query: (r, _) async => r['@type'] == 'getChat'
          ? {
              'id': 50,
              'video_chat': {'group_call_id': 88},
            }
          : info(88),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: Column(
            children: [
              ChatGroupCallBanner(
                key: const ValueKey('first'),
                chatId: 50,
                tdClient: td,
                dismissalStore: dismissalStore,
              ),
              ChatGroupCallBanner(
                key: const ValueKey('second'),
                chatId: 50,
                tdClient: td,
                dismissalStore: dismissalStore,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(banner(), findsNWidgets(2));
    await tester.tap(
      find.byKey(const ValueKey('dismiss-chat-group-call-banner')).first,
    );
    await tester.pump();
    expect(banner(), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dismissal does not hide another chat or another account', (
    tester,
  ) async {
    final td = TdClient.forTesting(
      clients: {0: 10, 1: 20},
      query: (r, _) async => r['@type'] == 'getChat'
          ? {
              'id': r['chat_id'],
              'video_chat': {'group_call_id': 88},
            }
          : info(88),
    );
    await mount(tester, td);
    await tester.tap(
      find.byKey(const ValueKey('dismiss-chat-group-call-banner')),
    );
    await tester.pump();
    expect(banner(), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: ChatGroupCallBanner(
            chatId: 51,
            tdClient: td,
            dismissalStore: dismissalStore,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(banner(), findsOneWidget);
    td.activateForTesting(1);
    await mount(tester, td, key: const ValueKey('other-account'));
    expect(banner(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'ended call never returns from late chat update or widget reopen',
    (tester) async {
      var calls = 0;
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async {
          calls++;
          return r['@type'] == 'getChat'
              ? {
                  'id': 50,
                  'video_chat': {'group_call_id': 88},
                }
              : info(88);
        },
      );
      await mount(tester, td);
      expect(banner(), findsOneWidget);
      expect(calls, 2);
      td.applyUpdateForTesting(call(88, active: false));
      await tester.pump();
      expect(banner(), findsNothing);
      td.applyUpdateForTesting(video(88));
      await tester.pump();
      expect(banner(), findsNothing);
      await mount(tester, td, key: const ValueKey('reopened'));
      expect(banner(), findsNothing);
      expect(calls, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('late initial chat query cannot restore an ended banner', (
    tester,
  ) async {
    final result = Completer<Map<String, dynamic>>();
    var calls = 0;
    final td = TdClient.forTesting(
      clients: {0: 10},
      query: (_, _) {
        calls++;
        return result.future;
      },
    );
    await mount(tester, td);
    td.applyUpdateForTesting(call(88, active: false));
    result.complete({
      'id': 50,
      'video_chat': {'group_call_id': 88},
    });
    await tester.pump();
    expect(banner(), findsNothing);
    expect(calls, 1);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'scheduled and unrelated account calls preserve banner; new call works',
    (tester) async {
      var calls = 0;
      final td = TdClient.forTesting(
        clients: {0: 10, 1: 20},
        query: (r, _) async {
          calls++;
          return r['@type'] == 'getChat'
              ? {
                  'id': 50,
                  'video_chat': {'group_call_id': 88},
                }
              : info(r['group_call_id'] as int, active: false, scheduled: 1);
        },
      );
      await mount(tester, td);
      expect(banner(), findsOneWidget);
      td.applyUpdateForTesting(call(88, active: false, client: 20));
      await tester.pump();
      expect(banner(), findsOneWidget);
      td.applyUpdateForTesting(call(88, active: false));
      await tester.pump();
      expect(banner(), findsNothing);
      td.applyUpdateForTesting(video(89));
      await tester.pump();
      expect(banner(), findsOneWidget);
      expect(calls, 3);
      td.applyUpdateForTesting({
        '@client_id': 10,
        '@type': 'updateConnectionState',
        'state': {'@type': 'connectionStateReady'},
      });
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 3);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
