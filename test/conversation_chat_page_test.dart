import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/ai/memory/memory_store.dart';
import 'package:navo/ai/semantic/semantic_search.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/channels/topic_comments_sheet.dart';
import 'package:navo/chat/anchored_transcript_viewport.dart';
import 'package:navo/chat/chat_initial_surface.dart';
import 'package:navo/chat/chat_scroll_overlays.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/chat/chat_view.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/conversation_history_repository.dart';
import 'package:navo/chat/desktop_chat_paste.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/service_message_row.dart';
import 'package:navo/chat/topic_rail.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/components/navo_control_style.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/scroll_edge_frost.dart';
import 'package:navo/components/ui_components.dart' show DateSeparator;
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/settings/app_lock_controller.dart';
import 'package:navo/settings/repeat_controller.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/chat_wallpaper.dart';
import 'package:navo/theme/date_text.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PageModel extends ChatViewModel {
  PageModel({
    this.unread = 0,
    this.empty = false,
    this.messageCount = 40,
    super.chatId = 1,
    this.sendReceipts = false,
    super.receiptQuery,
    super.conversationQuery,
  }) : super(title: 'conversation', markReadOnOpen: false);
  @override
  void setDraft(
    String value, {
    String? formattedText,
    List<Map<String, dynamic>> entities = const [],
  }) {
    draft = value;
  }

  bool wasDisposed = false;
  @override
  void dispose() {
    wasDisposed = true;
    super.dispose();
  }

  final int unread;
  final bool sendReceipts;
  final bool empty;
  final int messageCount;
  @override
  bool get shouldAnchorUnread => unread >= 6;
  @override
  void onAppear() {}
  @override
  void onInitialContentRevealed() {}
  @override
  bool get canLoadOlder => false;
  @override
  bool get canLoadNewer => false;
  @override
  Future<void> prepareDisappear() async {}
  @override
  Future<bool> markExposedMessagesRead(
    Iterable<int> ids, {
    bool includeRegularMessages = true,
  }) async => sendReceipts
      ? super.markExposedMessagesRead(
          ids,
          includeRegularMessages: includeRegularMessages,
        )
      : true;

  void deliver() {
    unreadCount = unread;
    lastReadInboxId = (messageCount - unread) << 20;
    if (shouldAnchorUnread) {
      unreadDividerAfterMessageId = lastReadInboxId;
      unreadDividerCount = unread;
    }
    mergeHistoryPageForTesting({
      'messages': [
        for (var i = 1; i <= (empty ? 0 : messageCount); i++)
          {
            '@type': 'message',
            'id': i << 20,
            'chat_id': chatId,
            'date': i,
            'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
            'content': {
              '@type': 'messageText',
              'text': {
                '@type': 'formattedText',
                'text': 'message $i',
                'entities': [],
              },
            },
          },
      ],
    });
    initialLoaded = true;
    notifyTranscript();
  }
}

class RetryingHistoryPageModel extends PageModel {
  final retry = Completer<void>();
  bool failFirstOpen = true;

  @override
  void onAppear() {
    if (failFirstOpen) return;
    unawaited(
      retry.future.then((_) {
        if (!wasDisposed) deliver();
      }),
    );
  }
}

class ReadTrackingPageModel extends PageModel {
  ReadTrackingPageModel() : super(messageCount: 1);

  final List<List<int>> readBatches = [];

  @override
  Future<bool> markExposedMessagesRead(
    Iterable<int> ids, {
    bool includeRegularMessages = true,
  }) async {
    final batch = ids.where((id) => id > 0).toList();
    readBatches.add(batch);
    if (includeRegularMessages && batch.isNotEmpty) {
      final through = batch.reduce((a, b) => a > b ? a : b);
      if (through > lastReadInboxId) lastReadInboxId = through;
      unreadCount = 0;
    }
    return true;
  }
}

class PagingStalledPageModel extends PageModel {
  @override
  bool get historyPagingStalled => true;
}

Widget conversationTestHost(SharedPreferences prefs, Widget child) =>
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeController(prefs)),
        ChangeNotifierProvider(create: (_) => AccountStore(prefs)),
        ChangeNotifierProvider.value(value: AppLockController.shared),
        ChangeNotifierProvider(create: (_) => SummaryController(prefs)),
        ChangeNotifierProvider(create: (_) => SemanticSearchController(prefs)),
        ChangeNotifierProvider(create: (_) => ChatMemoryStore(prefs)),
        ChangeNotifierProvider.value(value: RepeatController.shared),
      ],
      child: MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: child,
      ),
    );

void main() {
  testWidgets(
    'comments recover on reconnect and stop at an overlapping last page',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var offline = true;
      final cursors = <int>[];
      final td = TdClient.forTesting(
        clients: {0: 77},
        query: (request, _) async {
          if (request['@type'] == 'getMessageProperties') {
            return {'can_get_message_thread': true};
          }
          if (request['@type'] == 'getMessageThread') {
            return {'chat_id': 1, 'message_thread_id': 9};
          }
          if (request['@type'] != 'getMessageThreadHistory') {
            throw StateError('Unexpected query');
          }
          cursors.add(request['from_message_id'] as int);
          if (offline) throw TimeoutException('offline');
          return {
            'messages': [
              {
                '@type': 'message',
                'id': 10,
                'chat_id': 1,
                'date': 10,
                'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
                'content': {
                  '@type': 'messageText',
                  'text': {
                    '@type': 'formattedText',
                    'text': 'first comment',
                    'entities': [],
                  },
                },
              },
            ],
          };
        },
      );
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          Scaffold(
            body: TopicCommentsSheet(
              client: td,
              chatId: 1,
              message: ChatMessage(
                id: 8,
                chatId: 1,
                text: 'post',
                isOutgoing: false,
                date: 8,
              ),
              loadSender: (_) async => throw TimeoutException('no avatar'),
              onSent: () => fail('must not send'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      final retry = find.text(
        AppStrings.t(AppStringKeys.chatInitialRequestRetry),
      );
      expect(retry, findsOneWidget);
      offline = false;
      td.applyUpdateForTesting({
        '@type': 'updateConnectionState',
        '@client_id': 77,
        'state': {'@type': 'connectionStateReady'},
      });
      await tester.pump();
      await tester.pumpAndSettle();
      expect(cursors, [0, 0, 0, 10]);
      expect(retry, findsNothing);
      final pane = tester.widget<AnchoredTranscriptViewport>(
        find.byType(AnchoredTranscriptViewport),
      );
      expect(pane.session.exposure?.messageIds, [10]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('empty direct message topics do not imply a failed load', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PageModel(messageCount: 1)
      ..isDirectMessagesGroup = true
      ..isAdministeredDirectMessagesGroup = true;
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(
          chatId: 1,
          title: 'conversation',
          topicRailVertical: false,
          modelFactory: () => vm,
        ),
      ),
    );
    vm.deliver();
    await tester.pumpAndSettle();
    expect(tester.widget<TopicRail>(find.byType(TopicRail)).itemCount, 1);
    expect(find.text(AppStrings.t(AppStringKeys.startupRetry)), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'topic rail restores the user choice on reopening the same chat',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      Future<void> open(int id) async {
        final vm = PageModel(chatId: id, messageCount: 2)
          ..isDirectMessagesGroup = true
          ..isAdministeredDirectMessagesGroup = true
          ..dmTopics = [
            DmTopicOption(id: 5, senderId: 7, senderName: 'Sender'),
          ];
        await tester.pumpWidget(
          conversationTestHost(
            prefs,
            ChatView(
              chatId: id,
              title: 'conversation',
              topicRailVertical: false,
              modelFactory: () => vm,
            ),
          ),
        );
        vm.deliver();
        await tester.pumpAndSettle();
      }

      Future<void> close() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await prefs.reload();
      }

      final rail = find.byType(TopicRail);
      await open(1);
      expect(tester.widget<TopicRail>(rail).vertical, isFalse);
      await tester.tap(
        find.descendant(of: rail, matching: find.byType(NavoGlassIconButton)),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TopicRail>(rail).vertical, isTrue);
      await close();
      await open(2);
      expect(tester.widget<TopicRail>(rail).vertical, isFalse);
      await close();
      await open(1);
      expect(tester.widget<TopicRail>(rail).vertical, isTrue);
      await close();
    },
  );

  testWidgets(
    'chat shows one date at local midnight and one unread line after outgoing messages',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel();
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
        ),
      );
      final dates = [
        DateTime(2025, 12, 31, 4, 27),
        DateTime(2025, 12, 31, 23, 59, 59),
        DateTime(2026, 1, 1, 0, 0, 1),
        DateTime(2026, 1, 1, 9, 51),
      ];
      vm.messages = [
        for (var i = 0; i < dates.length; i++)
          ChatMessage(
            id: (i + 1) << 20,
            isOutgoing: i == 1,
            text: 'row $i',
            date: dates[i].millisecondsSinceEpoch ~/ 1000,
          ),
      ];
      vm.unreadDividerAfterMessageId = 1 << 20;
      vm.unreadDividerCount = 2;
      vm.initialLoaded = true;
      vm.notifyTranscript();
      await tester.pumpAndSettle();
      final separator = find.byType(DateSeparator);
      expect(separator, findsOneWidget);
      expect(tester.widget<DateSeparator>(separator).unix, vm.messages[2].date);
      expect(
        find.descendant(
          of: separator,
          matching: find.text(DateText.separatorLabel(vm.messages[2].date)),
        ),
        findsOneWidget,
      );
      expect(find.text('04:27'), findsOneWidget);
      expect(find.text('09:51'), findsOneWidget);
      final unread = find.text(
        AppStringKeys.chatNewMessagesDivider.l10n(tester.element(separator)),
      );
      expect(unread, findsOneWidget);
      expect(
        tester.getTopLeft(unread).dy,
        lessThan(tester.getTopLeft(find.text('row 2')).dy),
      );
      vm.clearUnreadDivider();
      await tester.pump();
      expect(unread, findsNothing);
      expect(separator, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('an unread boundary inside an album uses its single row', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PageModel();
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.messages = [
      for (var i = 1; i <= 2; i++)
        ChatMessage(
          id: i << 20,
          isOutgoing: false,
          text: '',
          date: 1760000000 + i,
          contentType: 'messagePhoto',
          mediaAlbumId: 99,
          image: TdFileRef(id: 0),
          imageWidth: 120,
          imageHeight: 120,
        ),
    ];
    vm.unreadDividerAfterMessageId = 1 << 20;
    vm.unreadDividerCount = 1;
    vm.initialLoaded = true;
    vm.notifyTranscript();
    await tester.pumpAndSettle();
    final album = find.byKey(const ValueKey('album-99'));
    expect(album, findsOneWidget);
    final unread = AppStringKeys.chatNewMessagesDivider.l10n(
      tester.element(album),
    );
    expect(
      find.descendant(of: album, matching: find.text(unread)),
      findsOneWidget,
    );
    expect(find.byType(DateSeparator), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'desktop paste reaches the current chat from outside its composer',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel(empty: true);
      final sidebar = FocusNode();
      final search = FocusNode();
      addTearDown(sidebar.dispose);
      addTearDown(search.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      const nativeClipboard = MethodChannel('navo/clipboard');
      final clipboardCalls = <String>[];
      messenger.setMockMethodCallHandler(nativeClipboard, (call) async {
        clipboardCalls.add(call.method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(nativeClipboard, null),
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData')
          return {'text': 'desktop paste'};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          Scaffold(
            body: Row(
              children: [
                Focus(focusNode: sidebar, child: const Text('Sidebar')),
                SizedBox(width: 140, child: TextField(focusNode: search)),
                Expanded(
                  child: ChatView(
                    chatId: 1,
                    title: 'conversation',
                    modelFactory: () => vm,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      sidebar.requestFocus();
      await tester.pump();
      expect(sidebar.hasPrimaryFocus, isTrue);
      final shortcut = tester.widget<DesktopChatPasteShortcuts>(
        find.byType(DesktopChatPasteShortcuts),
      );
      expect(shortcut.canPaste(), isTrue);
      expect(shortcut.controller.handler, isNotNull);

      final modifier = Platform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      Future<void> paste() async {
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      await paste();
      expect(clipboardCalls, ['readFiles', 'readImage']);
      expect(vm.draft, 'desktop paste');
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .focusNode
            .hasFocus,
        isTrue,
      );
      search.requestFocus();
      await tester.pump();
      await paste();
      expect(search.hasPrimaryFocus, isTrue);
      expect(vm.draft, 'desktop paste');
    },
    skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux),
  );

  testWidgets('desktop drop works while the visible window is inactive', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PageModel(empty: true);
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.deliver();
    vm.setEdit(
      ChatMessage(
        id: 7,
        text: '',
        date: 1,
        isOutgoing: true,
        contentType: 'messagePhoto',
        image: TdFileRef(id: 9),
      ),
    );
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    final target = tester.widget<DropTarget>(find.byType(DropTarget).first);
    expect(target.enable, isTrue);
    target.onDragDone!(
      DropDoneDetails(
        files: [DropItemFile('/tmp/test-replacement.png')],
        localPosition: Offset.zero,
        globalPosition: Offset.zero,
      ),
    );
    expect(vm.editingReplacementMedia?.path, '/tmp/test-replacement.png');
  }, skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux));

  for (final width in [380.0, 800.0]) {
    testWidgets(
      'messages scroll behind the pinned bar and composer at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 620));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final vm = PageModel();
        await tester.pumpWidget(
          conversationTestHost(
            prefs,
            ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
          ),
        );
        vm.deliver();
        await tester.pumpAndSettle();

        final viewport = find.byType(AnchoredTranscriptViewport);
        final viewportRect = tester.getRect(viewport);
        vm.pinnedMessage = vm.messages.first;
        vm.notifyTranscript();
        await tester.pumpAndSettle();
        final pin = find.ancestor(
          of: find.text('message 1'),
          matching: find.byType(glass.GlassContainer),
        );
        expect(pin, findsOneWidget);
        expect(tester.getRect(viewport), viewportRect);
        final topline = tester
            .widget<AnchoredTranscriptViewport>(viewport)
            .contentInsets
            .top;
        expect(
          tester.getBottomLeft(pin).dy,
          lessThanOrEqualTo(viewportRect.top + topline),
        );

        await tester.timedDrag(
          viewport,
          const Offset(0, 260),
          const Duration(milliseconds: 750),
        );
        await tester.pumpAndSettle();
        final jump = find.byType(ChatJumpToBottomButton);
        expect(jump, findsOneWidget);
        expect(tester.getRect(viewport), viewportRect);
        final composer = tester.getRect(find.byType(TextField));
        expect(viewportRect.bottom, greaterThan(composer.bottom));
        expect(tester.getBottomLeft(jump).dy, lessThanOrEqualTo(composer.top));
        final messages = find.descendant(
          of: viewport,
          matching: find.byType(MessageBubble),
        );
        final messageRects = messages
            .evaluate()
            .map((element) => tester.getRect(find.byWidget(element.widget)))
            .toList();
        final upperBand = Rect.fromLTRB(
          viewportRect.left,
          viewportRect.top,
          viewportRect.right,
          tester.getBottomLeft(pin).dy,
        );
        final lowerBand = Rect.fromLTRB(
          viewportRect.left,
          composer.top,
          viewportRect.right,
          viewportRect.bottom,
        );
        expect(messageRects.any((rect) => rect.overlaps(upperBand)), isTrue);
        expect(messageRects.any((rect) => rect.overlaps(lowerBand)), isTrue);

        await tester.tap(jump);
        await tester.pumpAndSettle();
        final latest = find.text('message 40');
        expect(latest, findsOneWidget);
        expect(
          tester.getBottomLeft(latest).dy,
          lessThanOrEqualTo(composer.top),
        );

        final scrollState = tester.state<AnchoredTranscriptViewportState>(
          viewport,
        );
        for (var attempt = 0; attempt < 3; attempt++) {
          scrollState.scrollBy(-10000);
          await tester.pumpAndSettle();
          if (scrollState.widget.session.exposure?.atOldest ?? false) break;
        }
        final oldest = find.descendant(
          of: viewport,
          matching: find.text('message 1'),
        );
        expect(oldest, findsOneWidget);
        expect(
          tester.getTopLeft(oldest).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(pin).dy),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'chat edge frost softens the backdrop and leaves controls active',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel(empty: true)..deliver();
      const wallpaper = Color(0xFF2CBA71);
      const paneRadius = BorderRadius.all(Radius.circular(28));
      final paintKey = GlobalKey();
      var backTaps = 0;
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          RepaintBoundary(
            key: paintKey,
            child: ColoredBox(
              color: wallpaper,
              child: EmbeddedWallpaperScope(
                showWallpaper: false,
                child: ScrollEdgeClipScope(
                  borderRadius: paneRadius,
                  child: ChatView(
                    chatId: 1,
                    title: 'conversation',
                    modelFactory: () => vm,
                    onBack: () => backTaps++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final localizations = MaterialLocalizations.of(
        tester.element(find.byType(ChatView)),
      );
      final back = find.byTooltip(localizations.backButtonTooltip);
      final title = find.ancestor(
        of: find.text('conversation'),
        matching: find.byType(glass.GlassContainer),
      );
      final attachment = find.byTooltip(localizations.moreButtonTooltip);
      final moreChatActions = find.byTooltip(
        AppStrings.t(AppStringKeys.chatMenuMore),
      );
      final search = find.byTooltip(
        AppStrings.t(AppStringKeys.chatSearchHistoryTitle),
      );
      final summary = find.byTooltip(
        AppStrings.t(AppStringKeys.summarySheetTitle),
      );
      final actions = find.ancestor(
        of: moreChatActions,
        matching: find.byType(NavoGlassControlGroup),
      );
      expect(actions, findsOneWidget);
      final backCapsule = find.descendant(
        of: back,
        matching: find.byType(glass.GlassIconButton),
      );
      final actionCapsule = find.descendant(
        of: actions,
        matching: find.byType(glass.GlassContainer),
      );
      final titleRect = tester.getRect(title);
      expect(titleRect.height, NavoControlMetrics.visual);
      for (final capsule in [backCapsule, actionCapsule]) {
        final rect = tester.getRect(capsule);
        expect(rect.top, closeTo(titleRect.top, .01));
        expect(rect.bottom, closeTo(titleRect.bottom, .01));
      }
      for (final target in [back, search, summary, moreChatActions]) {
        expect(tester.getSize(target), Size.square(NavoControlMetrics.target));
      }
      for (final action in [search, summary, moreChatActions]) {
        expect(action, findsOneWidget);
        expect(find.descendant(of: actions, matching: action), findsOneWidget);
      }
      final searchRect = tester.getRect(search);
      final summaryRect = tester.getRect(summary);
      final moreRect = tester.getRect(moreChatActions);
      expect(searchRect.right, closeTo(summaryRect.left, 0.01));
      expect(summaryRect.right, closeTo(moreRect.left, 0.01));
      final field = find
          .ancestor(
            of: find.byType(TextField),
            matching: find.byType(glass.GlassContainer),
          )
          .first;
      expect(title, findsOneWidget);
      expect(field, findsOneWidget);
      final edge = find.byType(ScrollEdgeFrost);
      expect(edge, findsOneWidget);
      expect(tester.widget<ScrollEdgeFrost>(edge).borderRadius, paneRadius);
      final blur = find.descendant(
        of: edge,
        matching: find.byType(glass.ProgressiveBlur),
      );
      final strips = tester.widgetList<glass.ProgressiveBlur>(blur).toList();
      expect(strips.map((strip) => strip.direction), [
        glass.ProgressiveBlurDirection.topToBottom,
        glass.ProgressiveBlurDirection.bottomToTop,
      ]);
      expect(strips.first.backdropKey, isNotNull);
      expect(strips.last.backdropKey, same(strips.first.backdropKey));
      expect(tester.getRect(blur.first).bottom, greaterThan(titleRect.bottom));
      expect(
        tester.getRect(blur.last).top,
        lessThan(tester.getRect(field).top),
      );
      expect(
        tester.getRect(blur.first).bottom,
        lessThan(tester.getRect(blur.last).top),
      );
      void expectFrostWithinChrome() {
        final viewport = tester.getRect(edge);
        final insets = tester.widget<ScrollEdgeFrost>(edge).insets;
        expect(tester.getRect(blur.first).bottom, viewport.top + insets.top);
        expect(tester.getRect(blur.last).top, viewport.bottom - insets.bottom);
      }

      expectFrostWithinChrome();
      for (final control in [title, field]) {
        expect(
          find.ancestor(
            of: control,
            matching: find.byType(NavoSharedIconGlass),
          ),
          findsNothing,
        );
      }
      for (final button in [back, moreChatActions, attachment]) {
        expect(
          find.descendant(
            of: button,
            matching: find.byType(NavoGlassIconButton),
          ),
          findsOneWidget,
        );
      }

      Future<void> expectTintedWallpaperBetween(
        Finder button,
        Finder surface,
      ) async {
        final buttonRect = tester.getRect(button);
        final surfaceRect = tester.getRect(surface);
        final gap = Offset(
          (buttonRect.right + surfaceRect.left) / 2,
          buttonRect.center.dy,
        );
        final boundary =
            paintKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final point = boundary.globalToLocal(gap);
        final pixel = await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = (await image.toByteData())!;
            final byteOffset =
                (point.dy.floor() * image.width + point.dx.floor()) * 4;
            return Color.fromARGB(
              bytes.getUint8(byteOffset + 3),
              bytes.getUint8(byteOffset),
              bytes.getUint8(byteOffset + 1),
              bytes.getUint8(byteOffset + 2),
            );
          } finally {
            image.dispose();
          }
        });
        expect(pixel, isNotNull);
        expect(pixel!.g, greaterThan(pixel.r));
        expect(pixel.r, greaterThan(wallpaper.r));
        expect(pixel.r, lessThan(.5));
      }

      await expectTintedWallpaperBetween(back, title);
      await expectTintedWallpaperBetween(attachment, field);
      vm.pinnedMessage = ChatMessage(
        id: 7,
        text: 'pinned message',
        date: 1,
        isOutgoing: false,
        contentType: 'messageText',
      );
      vm.notifyTranscript();
      await tester.pumpAndSettle();
      expect(find.text('pinned message'), findsOneWidget);
      expectFrostWithinChrome();

      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(
        tester.widget<ScrollEdgeFrost>(edge).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(28)),
      );
      expectFrostWithinChrome();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.tap(attachment);
      await tester.pumpAndSettle();
      final close = find.byTooltip(localizations.closeButtonTooltip);
      expect(close, findsOneWidget);
      await tester.tap(back);
      expect(backTaps, 1);

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(280, 640);
      await tester.pumpAndSettle();
      expect(summary, findsNothing);
      expect(find.descendant(of: actions, matching: search), findsOneWidget);
      expect(
        tester.getRect(search).right,
        closeTo(tester.getRect(moreChatActions).left, .01),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final immediateLeave in [false, true]) {
    testWidgets(
      'visible chat clears list unread before receipt reply; immediate leave=$immediateLeave',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        ChatStateStore.shared.resetForTesting();
        addTearDown(ChatStateStore.shared.resetForTesting);
        final prefs = await SharedPreferences.getInstance();
        final reply = Completer<bool>();
        final requests = <Map<String, dynamic>>[];
        final vm = PageModel(
          unread: 1,
          messageCount: 1,
          sendReceipts: true,
          receiptQuery: (request, _) {
            requests.add(request);
            return reply.future;
          },
        );
        final summary = ChatSummary(
          id: 1,
          title: 'conversation',
          lastMessage: 'message 1',
          lastMessageId: 1 << 20,
          date: 1,
          unreadCount: 1,
          order: 1,
          isMuted: false,
        );
        final list = ChatListViewModel()..seedSummaryForTesting(summary);
        addTearDown(list.dispose);
        ChatStateStore.shared.seedChat({
          '@type': 'chat',
          'id': 1,
          'title': 'conversation',
          'type': {'@type': 'chatTypePrivate', 'user_id': 2},
          'unread_count': 1,
          'last_read_inbox_message_id': 0,
        });
        await tester.pumpWidget(
          conversationTestHost(
            prefs,
            ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
          ),
        );
        vm.deliver();
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 1));
        }
        final viewport = tester.widget<AnchoredTranscriptViewport>(
          find.byType(AnchoredTranscriptViewport),
        );
        expect(viewport.session.hasReadableContent, isTrue);
        expect(viewport.session.exposure!.messageIds, contains(1 << 20));
        expect(requests, hasLength(1));
        expect(requests.single['message_ids'], [1 << 20]);
        expect(summary.unreadCount, 0);
        expect(reply.isCompleted, isFalse);

        if (immediateLeave) {
          await tester.pumpWidget(const SizedBox());
        } else {
          // Repeated layout of the same visible message cannot delay the read
          // or issue duplicate requests while the first receipt is in flight.
          for (var i = 0; i < 40; i++) {
            vm.notifyTranscript();
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(requests, hasLength(1));
          expect(summary.unreadCount, 0);
          await tester.pumpWidget(const SizedBox());
        }
        reply.complete(true);
        await tester.pump(const Duration(milliseconds: 300));
        expect(requests, hasLength(1));
        expect(summary.unreadCount, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'hidden chat waits for visibility before reading exposed messages',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final prefs = await SharedPreferences.getInstance();
      final enabled = ValueNotifier(false);
      addTearDown(enabled.dispose);
      final vm = ReadTrackingPageModel();
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, visible, child) =>
                TickerMode(enabled: visible, child: child!),
            child: ChatView(
              chatId: 1,
              title: 'conversation',
              modelFactory: () => vm,
            ),
          ),
        ),
      );
      vm.deliver();
      vm.unreadCount = 1;
      vm.lastReadInboxId = 0;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(vm.readBatches, isEmpty);
      enabled.value = true;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(vm.readBatches, isNotEmpty);
      expect(vm.unreadCount, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets('same exposed row reads new reactions during continuous layout', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    ChatStateStore.shared.resetForTesting();
    addTearDown(ChatStateStore.shared.resetForTesting);
    final prefs = await SharedPreferences.getInstance();
    final requests = <Map<String, dynamic>>[];
    final vm = PageModel(
      messageCount: 1,
      sendReceipts: true,
      receiptQuery: (request, _) async {
        requests.add(request);
        return true;
      },
    );
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.deliver();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(requests, isEmpty);
    vm.messages.single.unreadReactionCount = 1;
    vm.unreadReactionCount = 1;
    for (var i = 0; i < 12; i++) {
      vm.notifyTranscript();
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(requests, hasLength(1));
    expect(requests.single['message_ids'], [1 << 20]);
    expect(vm.unreadReactionCount, 0);
    expect(vm.messages.single.unreadReactionCount, 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('opening unread history only reports rows inside the viewport', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    ChatStateStore.shared.resetForTesting();
    addTearDown(ChatStateStore.shared.resetForTesting);
    final prefs = await SharedPreferences.getInstance();
    final requests = <Map<String, dynamic>>[];
    final vm = PageModel(
      unread: 40,
      sendReceipts: true,
      receiptQuery: (request, _) async {
        requests.add(request);
        return true;
      },
    );
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.deliver();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final viewport = tester.widget<AnchoredTranscriptViewport>(
      find.byType(AnchoredTranscriptViewport),
    );
    final visible = viewport.session.exposure!.messageIds.toSet();
    expect(requests, isNotEmpty);
    for (final request in requests) {
      expect(
        visible.containsAll((request['message_ids'] as List).cast<int>()),
        isTrue,
      );
      expect(request['message_ids'], isNot(contains(40 << 20)));
    }
    expect(vm.unreadCount, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
  });

  for (final attention in ['unread', 'mention', 'reaction']) {
    testWidgets(
      'stationary visible $attention reads after a chrome-only update',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        ChatStateStore.shared.resetForTesting();
        addTearDown(ChatStateStore.shared.resetForTesting);
        final prefs = await SharedPreferences.getInstance();
        final requests = <Map<String, dynamic>>[];
        final reply = Completer<bool>();
        final vm = PageModel(
          messageCount: 1,
          sendReceipts: true,
          receiptQuery: (request, _) {
            requests.add(request);
            return reply.future;
          },
        );
        vm.applyChatHeaderForTesting({
          '@type': 'chat',
          'id': 1,
          'title': 'conversation',
          'type': {'@type': 'chatTypePrivate', 'user_id': 2},
          'last_message': {'@type': 'message', 'id': 1 << 20},
          'unread_count': 0,
          'last_read_inbox_message_id': 1 << 20,
        });
        await tester.pumpWidget(
          conversationTestHost(
            prefs,
            ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
          ),
        );
        vm.deliver();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(requests, isEmpty);
        if (attention == 'unread') {
          vm.unreadCount = 1;
        } else if (attention == 'mention') {
          vm.unreadMentionCount = 1;
          vm.messages.single.containsUnreadMention = true;
        } else {
          vm.unreadReactionCount = 1;
          vm.messages.single.unreadReactionCount = 1;
        }
        vm.notifyChrome(); // No transcript rebuild, scroll, or new exposure.
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(requests, hasLength(1));
        expect(vm.unreadCount, 0);
        expect(vm.unreadMentionCount, 0);
        expect(vm.unreadReactionCount, 0);
        reply.complete(true);
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  }

  testWidgets('chat does not expose speculative paging as Refresh UI', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PagingStalledPageModel();
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.deliver();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      find.widgetWithText(TextButton, AppStrings.t(AppStringKeys.summaryRetry)),
      findsNothing,
      reason: 'background pagination failures recover without blocking chat',
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final metadata in [false, true]) {
    testWidgets(
      'reconnect automatically opens a blocked chat (metadata=$metadata)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final vm = RetryingHistoryPageModel();
        await tester.pumpWidget(
          conversationTestHost(
            prefs,
            ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
          ),
        );
        if (metadata) {
          vm.initialMetadataError = true;
          vm.initialMetadataConnectionError = true;
        } else {
          vm.historyFailure = ConversationHistoryStatus.transientFailure;
        }
        vm.notifyTranscript();
        await tester.pump();
        final retry = find.text(
          AppStrings.t(
            metadata
                ? AppStringKeys.chatInitialConnectionRetry
                : AppStringKeys.chatInitialRequestRetry,
          ),
        );
        expect(
          retry,
          findsNothing,
          reason: 'initial transaction has not finished',
        );
        vm.initialLoaded = true;
        vm.notifyTranscript();
        await tester.pumpAndSettle();
        expect(retry, findsOneWidget);
        vm.failFirstOpen = false;
        vm.applyConversationUpdateForTesting({
          '@type': 'updateConnectionState',
          'state': {'@type': 'connectionStateReady'},
        });
        await tester.pump();
        expect(retry, findsNothing);
        vm.retry.complete();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ChatInitialSurface>(find.byType(ChatInitialSurface))
              .revealed,
          isTrue,
        );
        expect(find.text('message 40'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('live messages recover a failed initial read without a tap', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PageModel();
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.initialLoaded = true;
    vm.historyFailure = ConversationHistoryStatus.transientFailure;
    vm.notifyTranscript();
    await tester.pumpAndSettle();
    final retry = find.text(
      AppStrings.t(AppStringKeys.chatInitialRequestRetry),
    );
    expect(retry, findsOneWidget);
    vm.deliver();
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(
      tester
          .widget<ChatInitialSurface>(find.byType(ChatInitialSurface))
          .revealed,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'history retry clears the old failure and reveals recovered messages',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = RetryingHistoryPageModel();
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
        ),
      );
      vm.initialLoaded = true;
      vm.historyFailure = ConversationHistoryStatus.transientFailure;
      vm.notifyTranscript();
      await tester.pumpAndSettle();
      final retry = find.text(
        AppStrings.t(AppStringKeys.chatInitialRequestRetry),
      );
      expect(retry, findsOneWidget);
      vm.failFirstOpen = false;
      await tester.tap(retry);
      await tester.pump();
      expect(retry, findsNothing);
      expect(vm.initialHistoryError, isFalse);
      vm.retry.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChatInitialSurface>(find.byType(ChatInitialSurface))
            .revealed,
        isTrue,
      );
      expect(find.text('message 40'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('stale unread boundary falls back to an empty latest view', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PageModel(unread: 6, empty: true);
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.deliver();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final surface = tester.widget<ChatInitialSurface>(
      find.byType(ChatInitialSurface),
    );
    expect(surface.revealed, isTrue);
    expect(
      find.widgetWithText(TextButton, AppStrings.t(AppStringKeys.summaryRetry)),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('actual chat renders a pinned event from its loaded target', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PageModel();
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.deliver();
    vm.mergeHistoryPageForTesting({
      'messages': [
        {
          '@type': 'message',
          'id': 41 << 20,
          'chat_id': 1,
          'date': 41,
          'sender_id': {'@type': 'messageSenderUser', 'user_id': 0},
          'content': {'@type': 'messagePinMessage', 'message_id': 40 << 20},
        },
      ],
    });
    vm.notifyTranscript();
    await tester.pumpAndSettle();
    expect(find.byType(ServiceMessageRow), findsOneWidget);
    final rich = find
        .descendant(
          of: find.byType(ServiceMessageRow),
          matching: find.byType(RichText),
        )
        .first;
    final paragraph = tester.renderObject<RenderParagraph>(rich);
    expect(paragraph.text.toPlainText(), contains('message 40'));
    final viewport = tester.widget<AnchoredTranscriptViewport>(
      find.byType(AnchoredTranscriptViewport),
    );
    expect(viewport.session.hasReadableContent, isTrue);
    expect(
      tester.getSize(find.byType(ServiceMessageRow)).width,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets(
    'view-only update repaints metadata without rebuilding transcript',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel();
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      final revision = vm.transcriptListenable.value;
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageInteractionInfo',
        'chat_id': 1,
        'message_id': 40 << 20,
        'interaction_info': {'view_count': 2200},
      });
      await tester.pump();
      await tester.pump();
      expect(vm.transcriptListenable.value, revision);
      expect(find.text('2.2K'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
  testWidgets(
    'desktop text selection does not rebuild or move the transcript',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel();
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();

      final selectable = find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            widget.textSpan?.toPlainText() == 'message 40',
      );
      expect(selectable, findsOneWidget);
      final editable = find.descendant(
        of: selectable,
        matching: find.byType(EditableText),
      );
      final editableState = tester.state<EditableTextState>(editable);
      final editableWidget = tester.widget<EditableText>(editable);
      final scrollable = find
          .descendant(
            of: find.byType(AnchoredTranscriptViewport),
            matching: find.byType(Scrollable),
          )
          .first;
      final scrollPosition = tester.state<ScrollableState>(scrollable).position;
      final buildsBefore = vm.openTrace.builds;
      final pixelsBefore = scrollPosition.pixels;

      for (var extent = 1; extent <= 'message 40'.length; extent++) {
        editableState.userUpdateTextEditingValue(
          editableWidget.controller.value.copyWith(
            selection: TextSelection(baseOffset: 0, extentOffset: extent),
          ),
          SelectionChangedCause.drag,
        );
        await tester.pump();
      }

      expect(vm.openTrace.builds, buildsBefore);
      expect(scrollPosition.pixels, closeTo(pixelsBefore, 0.5));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
  testWidgets('selection showOnScreen cannot scroll the conversation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final vm = PageModel();
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
      ),
    );
    vm.deliver();
    await tester.pumpAndSettle();

    final selectable = find.byWidgetPredicate(
      (widget) =>
          widget is SelectableText &&
          widget.textSpan?.toPlainText() == 'message 40',
    );
    final editable = find.descendant(
      of: selectable,
      matching: find.byType(EditableText),
    );
    final renderEditable = tester
        .state<EditableTextState>(editable)
        .renderEditable;
    final scrollable = find
        .descendant(
          of: find.byType(AnchoredTranscriptViewport),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    final pixelsBefore = position.pixels;

    // Mirrors EditableText.bringIntoView while a desktop selection endpoint
    // is dragged beyond the current line. The request must stop at the
    // transcript viewport instead of changing its pixels.
    renderEditable.showOnScreen(
      rect: Rect.fromLTWH(0, -400, 1, 1),
      duration: Duration.zero,
    );
    await tester.pump();

    expect(position.pixels, closeTo(pixelsBefore, 0.5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets(
    'revealed actual chat paints message pixels, not just row geometry',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel();
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: conversationTestHost(
            prefs,
            ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
          ),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      final rect = tester.getRect(
        find.textContaining('message 40', findRichText: true).first,
      );
      expect(rect.width, greaterThan(0));
      final image =
          (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary)
              .toImageSync();
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      var dark = 0;
      for (var y = rect.top.ceil(); y < rect.bottom.floor(); y++) {
        for (var x = rect.left.ceil(); x < rect.right.floor(); x++) {
          final p = (y * image.width + x) * 4;
          if (bytes.getUint8(p) < 80 &&
              bytes.getUint8(p + 1) < 80 &&
              bytes.getUint8(p + 2) < 80)
            dark++;
        }
      }
      image.dispose();
      expect(dark, greaterThan(20));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
  testWidgets(
    'actual chat keeps latest visible with 1.4 text and keyboard resize',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel();
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.4)),
              child: ChatView(
                chatId: 1,
                title: '很长的中文聊天名称 Long conversation title',
                modelFactory: () => vm,
              ),
            ),
          ),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      final viewport = tester.widget<AnchoredTranscriptViewport>(
        find.byType(AnchoredTranscriptViewport),
      );
      expect(viewport.session.exposure!.atLatest, isTrue);
      expect(viewport.session.exposure!.messageIds, contains(40 << 20));
      final actions = find.byType(NavoGlassControlGroup);
      expect(actions, findsOneWidget);
      final title = find.ancestor(
        of: find.text(vm.headerTitle),
        matching: find.byType(glass.GlassContainer),
      );
      final titleRect = tester.getRect(title);
      expect(titleRect.height, greaterThan(NavoControlMetrics.visual));
      expect(
        tester.getRect(actions).center.dy,
        closeTo(titleRect.center.dy, .01),
      );
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(viewport.session.exposure!.atLatest, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'visible incoming message is read while aggregate unread count is still zero',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final prefs = await SharedPreferences.getInstance();
      final vm = ReadTrackingPageModel();
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      vm.readBatches.clear();

      const incomingId = 2 << 20;
      vm.mergeHistoryPageForTesting({
        'messages': [
          {
            '@type': 'message',
            'id': incomingId,
            'chat_id': 1,
            'date': 2,
            'is_outgoing': false,
            'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
            'content': {
              '@type': 'messageText',
              'text': {
                '@type': 'formattedText',
                'text': 'new reply',
                'entities': [],
              },
            },
          },
        ],
      });
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 120));

      final viewport = tester.widget<AnchoredTranscriptViewport>(
        find.byType(AnchoredTranscriptViewport),
      );
      expect(viewport.session.exposure!.messageIds, contains(incomingId));
      expect(vm.readBatches.any((batch) => batch.contains(incomingId)), isTrue);
      expect(vm.lastReadInboxId, incomingId);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'idle quote completion updates its region without rebuilding transcript',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel();
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
        ),
      );
      vm.deliver();
      final reply = vm.messages.last
        ..replyToMessageId = 999 << 20
        ..replyToChatId = 1
        ..replyQuoteState = ReplyQuoteState.resolving;
      await tester.pumpAndSettle();
      final before = vm.transcriptListenable.value;
      reply
        ..replyToPreview = 'late media caption'
        ..replyToSender = 'author'
        ..replyQuoteState = ReplyQuoteState.resolved;
      vm.replyQuoteUpdates.changed(reply.id);
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining('late media caption', findRichText: true),
        findsOneWidget,
      );
      expect(vm.transcriptListenable.value, before);
      final viewport = tester.widget<AnchoredTranscriptViewport>(
        find.byType(AnchoredTranscriptViewport),
      );
      expect(viewport.session.exposure!.atLatest, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('same widget slot A B A never reuses the previous chat model', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var model = PageModel(chatId: 1);
    late StateSetter update;
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        StatefulBuilder(
          builder: (_, setState) {
            update = setState;
            return ChatView(
              chatId: model.chatId,
              title: 'chat',
              modelFactory: () => model,
            );
          },
        ),
      ),
    );
    model.deliver();
    await tester.pumpAndSettle();
    for (final id in [2, 1]) {
      final previous = model;
      update(() => model = PageModel(chatId: id));
      await tester.pump();
      expect(previous.wasDisposed, isTrue);
      model.deliver();
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final viewport = tester.widget<AnchoredTranscriptViewport>(
        find.byType(AnchoredTranscriptViewport),
      );
      expect(viewport.session.scope!.chatId, id);
      expect(viewport.session.hasReadableContent, isTrue);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final count in [-1, 0, 1, 5, 6, 22]) {
    testWidgets('actual chat idle reveal and correct landing: unread $count', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel(unread: count < 0 ? 0 : count, empty: count < 0);
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'conversation', modelFactory: () => vm),
        ),
      );
      await tester.pump();
      vm.deliver();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.takeException(), isNull);
      expect(find.byType(AnchoredTranscriptViewport), findsOneWidget);
      expect(
        tester
            .widget<ChatInitialSurface>(find.byType(ChatInitialSurface))
            .revealed,
        isTrue,
      );
      final viewport = tester.state<AnchoredTranscriptViewportState>(
        find.byType(AnchoredTranscriptViewport),
      );
      final exposure = (tester.widget<AnchoredTranscriptViewport>(
        find.byType(AnchoredTranscriptViewport),
      )).session.exposure!;
      if (count >= 6) {
        expect(exposure.messageIds, contains((41 - count) << 20));
      } else if (count >= 0) {
        expect(exposure.atLatest, isTrue);
        expect(exposure.messageIds, contains(40 << 20));
      }
      final before = viewport.controller.position;
      vm.notifyListeners();
      vm.notifyListeners();
      await tester.pump();
      expect(identical(before, viewport.controller.position), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
