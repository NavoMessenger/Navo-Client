import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_picker_search.dart';
import 'package:navo/chat/chat_picker_view.dart';
import 'package:navo/chat/forward_options.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'settings picker preserves unloaded IDs when adding a server search hit',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final calls = <String>[];
      final client = TdClient.forTesting(
        clients: {0: 77},
        query: (request, _) async {
          calls.add(request['@type'] as String);
          switch (request['@type']) {
            case 'loadChats':
              throw TdError({'code': 404});
            case 'searchChatsOnServer':
              return {
                'chat_ids': [-12],
              };
            case 'getChat':
              return {
                'id': -12,
                'title': 'Group twelve',
                'type': {'@type': 'chatTypeBasicGroup', 'basic_group_id': 12},
              };
            default:
              return {};
          }
        },
      );
      Set<int>? selected;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await Navigator.push<Set<int>>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ChatPickerView(
                        client: client,
                        initiallySelected: const {987},
                      ),
                    ),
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
      await tester.enterText(find.byType(TextField), 'twelve');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Group twelve'));
      await tester.pump();
      await tester.tap(find.textContaining('(2)'));
      await tester.pumpAndSettle();
      expect(selected, {987, -12});
      expect(calls, isNot(contains('getContacts')));
      expect(calls, isNot(contains('forwardMessages')));
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );

  testWidgets(
    'contact 501 is reachable by scrolling without hydrating all contacts on open',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final loaded = <int>{};
      final client = TdClient.forTesting(
        clients: {0: 77},
        query: (r, _) async {
          switch (r['@type']) {
            case 'loadChats':
              throw TdError({'code': 404});
            case 'getChats':
              return {'chat_ids': <int>[]};
            case 'getContacts':
              return {'user_ids': List.generate(501, (i) => i + 1)};
            case 'getUser':
              final id = r['user_id'] as int;
              loaded.add(id);
              return {
                'id': id,
                'first_name': 'Contact $id',
                'type': {'@type': 'userTypeRegular'},
              };
            default:
              return {};
          }
        },
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: ChatPickerView(
              client: client,
              forwardFrom: 7,
              forwardIds: const [1],
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(loaded.length, inInclusiveRange(1, 60));
      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (var page = 0; page < 12 && !loaded.contains(501); page++) {
        scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }
      }
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      expect(loaded, contains(501));
      expect(find.text('Contact 501'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );

  testWidgets(
    'main and archive continue past initial projections even after loadChats 404',
    (tester) async {
      final limits = <String, Set<int>>{};
      final td = TdClient.forTesting(
        clients: {0: 5},
        query: (r, _) async {
          if (r['@type'] == 'loadChats') throw TdError({'code': 404});
          if (r['@type'] != 'getChats') return {};
          final type = r['chat_list']['@type'] as String;
          final limit = r['limit'] as int;
          (limits[type] ??= <int>{}).add(limit);
          final main = type == 'chatListMain';
          return {
            'chat_ids': List.generate(
              main ? 121 : 134,
              (i) => main ? i + 1 : 122 + i,
            ).take(limit).toList(),
          };
        },
      );
      final vm = ChatListViewModel(client: td);
      for (var id = 1; id <= 255; id++) {
        vm.seedSummaryForTesting(
          ChatSummary(
            id: id,
            title: 'Chat $id',
            lastMessage: '',
            lastMessageId: 0,
            date: 0,
            unreadCount: 0,
            order: id <= 121 ? id : 0,
            archiveOrder: id <= 121 ? 0 : id,
            isMuted: false,
          ),
        );
      }
      await vm.loadPickerPage();
      expect(vm.pickerHasMore, isTrue);
      expect(vm.isActiveListExhausted, isFalse);
      expect(vm.archiveHasMore, isTrue);
      await vm.loadPickerPage();
      expect(vm.pickerHasMore, isFalse);
      expect(vm.isActiveListExhausted, isTrue);
      expect(vm.archiveHasMore, isFalse);
      await tester.pump();
      expect(vm.chats.length, 121);
      expect(vm.archived.length, 134);
      expect(limits['chatListMain'], {100, 200});
      expect(limits['chatListArchive'], {100, 200});
      vm.dispose();
    },
  );

  test(
    'switching accounts during preflight never forwards to the new account',
    () async {
      late final TdClient td;
      final sent = <int>[];
      td = TdClient.forTesting(
        clients: {0: 5, 1: 6},
        query: (r, client) async {
          if (r['@type'] == 'getMessageProperties') {
            td.activateForTesting(1);
            return {'can_be_forwarded': true};
          }
          sent.add(client);
          return {};
        },
      );
      await expectLater(
        forwardMessagesWithOptions(
          client: td,
          targetChatId: 10,
          fromChatId: 11,
          messageIds: [42],
        ),
        throwsStateError,
      );
      expect(sent, isEmpty);
    },
  );

  test(
    'lookup normalizes links and @, and discards a late server response',
    () async {
      expect(pickerQuery(' https://t.me/User_01/52 '), 'User_01');
      final server = Completer<Map<String, dynamic>>();
      final hits = <int>[];
      var current = true;
      final run = searchPickerTargets(
        ' @user_name ',
        query: (request) async {
          if (request['@type'] == 'searchPublicChat') {
            expect(request['username'], 'user_name');
            return {'id': 2};
          }
          expect(request['query'], 'user_name');
          return switch (request['@type']) {
            'searchChats' => {
              'chat_ids': [1],
            },
            'searchPublicChats' => {
              'chat_ids': [2],
            },
            'searchContacts' => {
              'user_ids': [3],
            },
            'searchChatsOnServer' => server.future,
            _ => fail('unexpected request'),
          };
        },
        current: () => current,
        append: (ids, contacts) async {
          hits.addAll(ids);
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(hits, unorderedEquals([1, 2, 3]));
      current = false;
      server.complete({
        'chat_ids': [4],
      });
      await run;
      expect(hits, isNot(contains(4)));
    },
  );
  test('load a short archive, reread after TDLib finishes', () async {
    var reads = 0;
    final result = await pickerChatPage(
      (r) async {
        expect(r['chat_list'], {'@type': 'chatListArchive'});
        if (r['@type'] == 'loadChats') throw TdError({'code': 404});
        return {
          'chat_ids': ++reads == 1 ? [1] : [1, 2],
        };
      },
      'chatListArchive',
      80,
    );
    expect(result.ids, [1, 2]);
    expect(result.more, isFalse);
  });
  test(
    'channel owners and posting admins remain eligible even with read-only defaults',
    () async {
      final chat = {
        'type': {
          '@type': 'chatTypeSupergroup',
          'is_channel': true,
          'supergroup_id': 77,
        },
        'permissions': {'can_send_basic_messages': false},
      };
      for (final role in [
        'Creator',
        'Administrator',
        'Member',
        'Left',
        'Banned',
      ]) {
        final allowed = await canForwardToChat(
          chat,
          (_) async => {
            'status': {
              '@type': 'chatMemberStatus$role',
              'rights': {'can_post_messages': true},
            },
          },
        );
        expect(allowed, role == 'Creator' || role == 'Administrator');
      }
    },
  );
  test(
    'sort, deduplicate and batch, keeping topic and caption options',
    () async {
      final batches = <List<int>>[];
      await submitForward(
        query: (r) async {
          if (r['@type'] == 'getMessageProperties') {
            return {'can_be_copied': true};
          }
          expect(r['send_copy'], true);
          expect(r['remove_caption'], true);
          expect(r['topic_id'], {
            '@type': 'messageTopicForum',
            'forum_topic_id': 7,
          });
          final ids = r['message_ids'] as List<int>;
          batches.add(ids);
          return {
            'messages': [
              for (final id in ids) {'id': id},
            ],
          };
        },
        targetChatId: 1,
        fromChatId: 2,
        messageIds: [for (var i = 101; i > 0; i--) i, 1],
        options: const ForwardOptions(removeCaption: true),
        topicId: const {'@type': 'messageTopicForum', 'forum_topic_id': 7},
      );
      expect(batches.map((b) => b.length), [100, 1]);
      expect(batches.expand((b) => b), List.generate(101, (i) => i + 1));
    },
  );
  test('protected and secret copies cannot bypass preflight', () async {
    for (final secret in [false, true]) {
      await expectLater(
        submitForward(
          query: (r) async {
            expect(r['@type'], 'getMessageProperties');
            return {
              'can_be_forwarded': false,
              'can_be_copied': true,
              'can_be_copied_to_secret_chat': false,
            };
          },
          targetChatId: 1,
          fromChatId: 2,
          messageIds: [1],
          secret: secret,
        ),
        throwsA(isA<ForwardBlockedException>()),
      );
    }
  });
  test(
    'null or immediately failed messages are not counted as successful',
    () async {
      await expectLater(
        submitForward(
          query: (r) async => r['@type'] == 'getMessageProperties'
              ? {'can_be_forwarded': true}
              : {
                  'messages': [
                    {'id': 1},
                    null,
                    {
                      'id': 3,
                      'sending_state': {'@type': 'messageSendingStateFailed'},
                    },
                  ],
                },
          targetChatId: 1,
          fromChatId: 2,
          messageIds: [1, 2, 3],
        ),
        throwsA(isA<ForwardIncomplete>().having((e) => e.sent, 'accepted', 1)),
      );
    },
  );
  testWidgets(
    'search beyond loaded rows, deduplicate, select across queries, explicitly send',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final sends = <int>[];
      final client = TdClient.forTesting(
        clients: {0: 11},
        query: (r, client) async {
          expect(client, 11);
          final id = r['query'] == 'first' ? 101 : 202;
          switch (r['@type']) {
            case 'getChats':
              return {'chat_ids': <int>[]};
            case 'loadChats':
              throw TdError({'code': 404});
            case 'getContacts':
              return {'user_ids': <int>[]};
            case 'searchChatsOnServer':
            case 'searchPublicChats':
              return {
                'chat_ids': [id],
              };
            case 'searchContacts':
              return {
                'user_ids': [id],
              };
            case 'getUser':
              return {
                'id': r['user_id'],
                'first_name': 'Peer ${r['user_id']}',
                'type': {'@type': 'userTypeRegular'},
              };
            case 'getChat':
              return {
                'id': r['chat_id'],
                'title': 'Peer ${r['chat_id']}',
                'type': {'@type': 'chatTypePrivate', 'user_id': r['chat_id']},
              };
            case 'getMessageProperties':
              return {'can_be_forwarded': true};
            case 'forwardMessages':
              sends.add(r['chat_id'] as int);
              return {
                'messages': [
                  {'id': 44},
                ],
              };
            default:
              return {};
          }
        },
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<String>(
                      builder: (_) => ChatPickerView(
                        client: client,
                        forwardFrom: 3,
                        forwardIds: const [44],
                        hasCaption: false,
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      for (final pair in [('@first', 101), ('second', 202)]) {
        await tester.enterText(find.byType(TextField).first, pair.$1);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.text('Peer ${pair.$2}'), findsOneWidget);
        await tester.tap(find.text('Peer ${pair.$2}'));
        await tester.pump();
      }
      expect(sends, isEmpty);
      expect(find.byType(InputChip), findsNWidgets(2));
      await tester.tap(
        find.text('${AppStrings.t(AppStringKeys.composerSend)} (2)'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(sends, [101, 202]);
      expect(find.byType(ChatPickerView), findsNothing);
      await tester.pumpWidget(const SizedBox());
      theme.dispose();
    },
  );
}
