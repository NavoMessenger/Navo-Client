import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chat/chat_account_info_card.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/tdlib/service_message_event.dart';
import 'package:navo/tdlib/service_message_presentation.dart';
import 'package:navo/chat/service_message_repository.dart';
import 'package:navo/chat/service_message_row.dart';
import 'package:navo/chat/message_reaction_chip.dart';

Map<String, dynamic> raw(int id, {Map<String, dynamic>? content}) => {
  '@type': 'message',
  'id': id,
  'chat_id': 1,
  'date': 1,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 0},
  'content':
      content ??
      {
        '@type': 'messageText',
        'text': {
          '@type': 'formattedText',
          'text': 'Instant preview',
          'entities': [],
        },
      },
};
ServiceMessageEvent event(
  String type, [
  Map<String, dynamic> fields = const {},
]) => ServiceMessageEvent.fromJson(
  {'@type': type, ...fields},
  {'@type': 'messageSenderUser', 'user_id': 2},
);
String prose(ServiceMessageEvent e) => ServiceMessagePresentation.resolve(
  e,
  chinese: true,
  chatId: 1,
  actorName: 'Alice',
  users: {3: 'Bob'},
).text;
void main() {
  testWidgets(
    'system price notice shows and updates its reactions below the text',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      final repository = ServiceMessageRepository(
        query: (_, _) async => {},
        lookup: (_, _) => null,
      );
      addTearDown(repository.dispose);
      final message = TDParse.message({
        ...raw(
          89,
          content: {
            '@type': 'messageDirectMessagePriceChanged',
            'is_enabled': true,
            'paid_message_star_count': 10,
          },
        ),
        'interaction_info': {
          'reactions': {
            'reactions': [
              {
                'type': {'@type': 'reactionTypeEmoji', 'emoji': '❤️'},
                'total_count': 9,
              },
              {
                'type': {'@type': 'reactionTypeEmoji', 'emoji': '🔥'},
                'total_count': 2,
                'is_chosen': true,
              },
            ],
          },
        },
      })!;
      MessageReaction? toggled;
      ChatMessage? opened;
      Widget host() => ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: ServiceMessageRow(
                  message: message,
                  chatTitle: 'Navo Messenger',
                  isChannel: true,
                  repository: repository,
                  onToggleReaction: (reaction) => toggled = reaction,
                  onShowReactionUsers: (source, _) => opened = source,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(host());
      final chips = find.byType(MessageReactionChip);
      expect(chips, findsNWidgets(2));
      expect(find.text('9'), findsOneWidget);
      final label = find.textContaining('10', findRichText: true);
      expect(label, findsOneWidget);
      expect(
        tester.getTopLeft(chips.first).dy,
        greaterThan(tester.getBottomLeft(label).dy),
      );
      final chosen = tester.widget<MessageReactionChip>(chips.last);
      expect(chosen.reaction.chosen, isTrue);
      await tester.tap(chips.last);
      expect(toggled?.emoji, '🔥');
      await tester.longPress(chips.first);
      expect(opened, same(message));

      TDParse.applyInteractionInfo(message, const {
        'reactions': {'reactions': []},
      });
      await tester.pumpWidget(host());
      expect(chips, findsNothing);
      expect(label, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('video chat service messages use live-stream wording in channels', () {
    final cases = <String, String>{
      'messageVideoChatScheduled': '预约了频道直播',
      'messageVideoChatStarted': '开始了频道直播',
      'messageVideoChatEnded': '频道直播已结束',
    };
    for (final entry in cases.entries) {
      final service = event(entry.key);
      final channel = ServiceMessagePresentation.resolve(
        service,
        chinese: true,
        chatId: 1,
        isChannel: true,
        actorName: '测试频道',
      ).text;
      final group = ServiceMessagePresentation.resolve(
        service,
        chinese: true,
        chatId: 2,
        actorName: '测试群',
      ).text;
      expect(channel, contains(entry.value));
      expect(channel, isNot(contains('群通话')));
      expect(group, contains('群通话'));
    }
    expect(
      ServiceMessagePresentation.resolve(
        event('messageVideoChatStarted'),
        chinese: false,
        chatId: 1,
        isChannel: true,
      ).text,
      contains('started a live stream'),
    );
  });

  test('channel chat-list preview uses live-stream wording', () {
    Map<String, dynamic> chat(bool channel) => {
      '@type': 'chat',
      'id': channel ? -1001 : -1002,
      'title': channel ? '测试频道' : '测试群',
      'type': {
        '@type': 'chatTypeSupergroup',
        'supergroup_id': channel ? 1 : 2,
        'is_channel': channel,
      },
      'last_message': raw(2, content: {'@type': 'messageVideoChatStarted'}),
    };
    expect(
      TDParse.chat(chat(true))!.lastMessage,
      anyOf(contains('直播'), contains('live stream')),
    );
    expect(
      TDParse.chat(chat(false))!.lastMessage,
      anyOf(contains('群通话'), contains('group call')),
    );
  });

  testWidgets('channel service card renders live-stream text', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final message = TDParse.message(
      raw(3, content: {'@type': 'messageVideoChatStarted'}),
    )!;
    final repository = ServiceMessageRepository(
      query: (_, _) async => {},
      lookup: (_, _) => null,
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: ServiceMessageRow(
              message: message,
              isChannel: true,
              repository: repository,
            ),
          ),
        ),
      ),
    );
    expect(
      find.textContaining('live stream', findRichText: true),
      findsWidgets,
    );
    expect(find.textContaining('group call', findRichText: true), findsNothing);
    await tester.pumpWidget(const SizedBox());
    repository.dispose();
    theme.dispose();
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'account and service notices share live glass tint in $brightness',
      (tester) async {
        SharedPreferences.setMockInitialValues({'glassTint.v1': 0});
        final theme = ThemeController(await SharedPreferences.getInstance());
        addTearDown(theme.dispose);
        late Color background;
        late Color foreground;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(
                brightness: brightness,
                extensions: [
                  brightness == Brightness.light
                      ? AppColors.light
                      : AppColors.dark,
                ],
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    background = serviceMessageBackgroundColor(context);
                    foreground = serviceMessageForegroundColor(context);
                    return const ChatAccountInfoCard(
                      displayName: 'Account info',
                      info: AccountInfoData(
                        registrationMonth: 11,
                        registrationYear: 2023,
                        phoneNumberCountryCode: 'BD',
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        final card = find.descendant(
          of: find.byType(ChatAccountInfoCard),
          matching: find.byType(glass.GlassContainer),
        );
        var previousAlpha = 0.0;
        for (final tint in [0, 50, 100]) {
          theme.glassTint = tint;
          await tester.pump();
          final settings = tester.widget<glass.GlassContainer>(card).settings!;
          expect(settings.glassColor, background);
          expect(settings.blur, 0);
          expect(background.a, greaterThan(previousAlpha));
          previousAlpha = background.a;
          for (final wallpaper in [Colors.white, Colors.black]) {
            expect(
              contrastRatio(
                foreground,
                compositeSurfaceColor(background, wallpaper),
              ),
              greaterThanOrEqualTo(4.5),
            );
          }
        }
        theme.glassPerformanceMode = GlassPerformanceMode.effects;
        await tester.pump();
        expect(
          tester.widget<glass.GlassContainer>(card).settings!.rimLight,
          greaterThan(0),
        );
        theme.glassPerformanceMode = GlassPerformanceMode.powerSave;
        await tester.pump();
        expect(tester.widget<glass.GlassContainer>(card).settings!.rimLight, 0);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.text('Account info'), findsOneWidget);
        theme.flushGlassTint();
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  test('forum action uses forum ID, not the sparse message ID', () {
    final m = TDParse.message({
      ...raw(
        900 << 20,
        content: {'@type': 'messageForumTopicCreated', 'name': 'Topic'},
      ),
      'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 900},
    })!;
    expect(m.serviceEvent!.topicId, 900);
    final p = ServiceMessagePresentation.resolve(
      m.serviceEvent!,
      chinese: true,
      chatId: 1,
    );
    expect(
      p.parts
          .where((p) => p.action?.kind == ServiceActionKind.topic)
          .single
          .action!
          .id,
      900,
    );
  });
  testWidgets('replacement event rejects late target results', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final pending = <int, Completer<Map<String, dynamic>>>{};
    final repository = ServiceMessageRepository(
      lookup: (_, __) => null,
      query: (r, t) => pending
          .putIfAbsent(
            r['message_id'] as int,
            Completer<Map<String, dynamic>>.new,
          )
          .future,
    );
    ChatMessage pinned(int target) => TDParse.message(
      raw(1, content: {'@type': 'messagePinMessage', 'message_id': target}),
    )!;
    var message = pinned(21);
    late StateSetter change;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, set) {
                change = set;
                return ServiceMessageRow(
                  message: message,
                  repository: repository,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    change(() => message = pinned(22));
    await tester.pump();
    await tester.pump();
    pending[22]!.complete(
      raw(
        22,
        content: {
          '@type': 'messageText',
          'text': {'text': 'NEW TARGET', 'entities': []},
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    pending[21]!.complete(
      raw(
        21,
        content: {
          '@type': 'messageText',
          'text': {'text': 'OLD TARGET', 'entities': []},
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining('NEW TARGET', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('OLD TARGET', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    repository.dispose();
    theme.dispose();
  });
  for (final type in ServiceMessageEvent.labels.keys) {
    test('typed fixture: $type', () {
      final m = TDParse.message(
        raw(
          100,
          content: {
            '@type': type,
            'title': 'Title',
            'name': 'Topic',
            'text': 'Custom event',
            'member_user_ids': [3],
            'user_id': 3,
            'message_id': 88,
            'is_closed': true,
            'is_hidden': false,
            'currency': 'USD',
            'total_amount': 1250,
          },
        ),
      );
      expect(m!.isService, !ServiceMessageEvent.normalCardTypes.contains(type));
      expect(m.serviceEvent, isNotNull);
      final text = prose(m.serviceEvent!);
      expect(text, isNot(contains('系统消息')));
      expect(text.trim(), isNotEmpty);
    });
  }
  test('private payloads never reach event fields', () {
    final e = event('messagePaymentSuccessfulBot', {
      'invoice_payload': 'SECRET',
      'credentials': {'x': 'SECRET'},
      'data': 'SECRET',
      'total_amount': 100,
    });
    expect(e.fields.toString(), isNot(contains('SECRET')));
    expect(e.fields['total_amount'], 100);
  });
  test('member join, invite, leave and removal remain distinct', () {
    expect(
      prose(
        event('messageChatAddMembers', {
          'member_user_ids': [2],
        }),
      ),
      contains('加入了群组'),
    );
    expect(
      prose(
        event('messageChatAddMembers', {
          'member_user_ids': [3],
        }),
      ),
      contains('邀请了 Bob'),
    );
    expect(
      prose(event('messageChatDeleteMember', {'user_id': 2})),
      contains('退出了群组'),
    );
    expect(
      prose(event('messageChatDeleteMember', {'user_id': 3})),
      contains('移除了 Bob'),
    );
  });
  test('pinned target preserves channel identity and safe emoji summary', () {
    final e = ServiceMessageEvent.fromJson(
      {'@type': 'messagePinMessage', 'message_id': 20},
      {'@type': 'messageSenderChat', 'chat_id': -1001},
    );
    final p = ServiceMessagePresentation.resolve(
      e,
      chinese: true,
      chatId: -1001,
      actorName: 'Channel',
      target: ChatMessage(
        id: 20,
        isOutgoing: false,
        text: List.filled(50, '👨‍👩‍👧‍👦').join(),
        date: 1,
      ),
    );
    expect(p.parts.first.action!.kind, ServiceActionKind.chat);
    expect(p.parts.last.action!.id, 20);
    expect(p.text, endsWith('…”'));
    expect(p.text, contains('👨‍👩‍👧‍👦'));
  });
  test('cached target never performs network query', () async {
    final m = TDParse.message(raw(2))!;
    final repo = ServiceMessageRepository(
      query: (_, __) async => throw StateError('must not query'),
      lookup: (_, __) => m,
    );
    expect((await repo.target(1, 2)).message, same(m));
    repo.dispose();
  });
  test(
    'single flight and six slots, queue advances without UI input',
    () async {
      final blocks = <Completer<Map<String, dynamic>>>[];
      final repo = ServiceMessageRepository(
        query: (r, t) {
          final c = Completer<Map<String, dynamic>>();
          blocks.add(c);
          return c.future;
        },
        lookup: (_, __) => null,
      );
      final first = repo.target(1, 1), duplicate = repo.target(1, 1);
      expect(identical(first, duplicate), isTrue);
      final rest = [for (var i = 2; i <= 8; i++) repo.target(1, i)];
      await Future<void>.delayed(Duration.zero);
      expect(repo.activeCount, 6);
      expect(repo.queuedCount, 2);
      for (var i = 0; i < 6; i++) blocks[i].complete(raw(i + 1));
      await Future<void>.delayed(Duration.zero);
      expect(blocks.length, 8);
      blocks[6].complete(raw(7));
      blocks[7].complete(raw(8));
      await Future.wait([first, ...rest]);
      expect(repo.activeCount, 0);
      repo.dispose();
    },
  );
  test(
    'local miss then network success, permanent and transient distinct',
    () async {
      var count = 0;
      final repo = ServiceMessageRepository(
        query: (r, t) async {
          count++;
          return r['@type'] == 'getMessageLocally'
              ? {'@type': 'error', 'code': 404}
              : raw(9);
        },
        lookup: (_, __) => null,
      );
      expect((await repo.target(1, 9)).status, ServiceTargetStatus.ready);
      expect(count, 2);
      await repo.target(1, 9);
      expect(count, 2);
      repo.dispose();
      final missing = ServiceMessageRepository(
        query: (_, __) async => {'@type': 'error', 'code': 404},
        lookup: (_, __) => null,
      );
      expect((await missing.target(1, 10)).status, ServiceTargetStatus.missing);
      missing.dispose();
    },
  );
  testWidgets(
    'stationary row hydrates its pinned summary without rebuilding parent',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final result = Completer<Map<String, dynamic>>();
      final repo = ServiceMessageRepository(
        query: (_, __) => result.future,
        lookup: (_, __) => null,
      );
      final m = TDParse.message(
        raw(1, content: {'@type': 'messagePinMessage', 'message_id': 2}),
      )!;
      var parentBuilds = 0;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: Builder(
                builder: (c) {
                  parentBuilds++;
                  return ServiceMessageRow(message: m, repository: repo);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      final before = parentBuilds;
      result.complete(raw(2));
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining('Instant preview', findRichText: true),
        findsOneWidget,
      );
      expect(parentBuilds, before);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      repo.dispose();
      theme.dispose();
    },
  );
}
