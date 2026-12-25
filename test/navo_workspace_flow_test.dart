import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/app/bottom_tab_destinations.dart';
import 'package:navo/app/main_tab_view.dart';
import 'package:navo/chat/chat_search_view.dart';
import 'package:navo/chat/chat_view.dart';
import 'package:navo/chat/chat_workspace.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/swipe_reply.dart';
import 'package:navo/chats/chat_folder_tabs.dart';
import 'package:navo/chats/chat_list_view_model.dart' show ChatFilterOption;
import 'package:navo/chats/chat_row_view.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/navo_component_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'conversation_chat_page_test.dart' show PageModel, conversationTestHost;

const _output = String.fromEnvironment('NAVO_UI_PREVIEW_DIR');
const _talk = [
  'Which route are we taking on Saturday?',
  'The lakeside loop. About 24 km.',
  'Can we stop for coffee on the way back?',
  'Absolutely. There’s a small cafe by the bridge.',
  'Meet at the south gate at 8?',
  'Sounds good. I’ll bring the pump.',
  'See you there!',
];

void _seed(PageModel vm) {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  vm.mergeHistoryPageForTesting({
    'messages': [
      for (var i = 0; i < _talk.length; i++)
        {
          '@type': 'message',
          'chat_id': vm.chatId,
          'id': (i + 1) << 20,
          'date': now - (_talk.length - i) * 120,
          'is_outgoing': i.isOdd,
          'sender_id': {
            '@type': 'messageSenderUser',
            'user_id': i.isOdd ? 1 : 2,
          },
          'content': {
            '@type': 'messageText',
            'text': {
              '@type': 'formattedText',
              'text': _talk[i],
              'entities': [],
            },
          },
        },
    ],
  });
  vm.initialLoaded = true;
  vm.notifyTranscript();
}

class _ListFixture extends StatelessWidget {
  const _ListFixture();

  @override
  Widget build(BuildContext context) {
    const filters = [
      ChatFilterOption(title: 'All'),
      ChatFilterOption(title: 'Friends', folderId: 1, colorId: 1),
      ChatFilterOption(title: 'Work', folderId: 2, colorId: 4),
      ChatFilterOption(title: 'News', folderId: 3, colorId: 2),
    ];
    final axis = chatFolderAxis(context, context.watch<ThemeController>());
    Widget folders() => ChatFolderTabs(
      axis: axis,
      filters: filters,
      selected: filters.first,
      onSelect: (_) {},
      onEditFolders: () {},
    );
    const titles = [
      'Saturday Ride',
      'Mila Chen',
      'Design Notes',
      'Alex Kim',
      'City Walks',
      'Theo Parker',
      'Weekend Club',
      'Lea Stone',
    ];
    const previews = [
      'See you there!',
      'I sent the photos',
      'A new color palette',
      'Lunch at 12?',
      'Meet at the bookshop',
      'That looks great',
      'Weekend plans',
      'See you soon',
    ];
    return Material(
      color: context.colors.background,
      child: Column(
        children: [
          const NavoPageHeader(title: Text('Messages')),
          const Padding(
            padding: EdgeInsets.all(12),
            child: NavoSearchField(placeholder: 'Search'),
          ),
          if (axis == Axis.horizontal) folders(),
          Expanded(
            child: Row(
              children: [
                if (axis == Axis.vertical) folders(),
                Expanded(
                  child: ListView(
                    children: [
                      for (var i = 0; i < titles.length; i++)
                        ChatRowView(
                          selected: i == 0,
                          chat: ChatSummary(
                            id: i + 1,
                            title: titles[i],
                            lastMessage: previews[i],
                            lastMessageId: i + 1,
                            date:
                                DateTime.now().millisecondsSinceEpoch ~/ 1000 -
                                i * 720,
                            unreadCount: i == 1
                                ? 3
                                : i == 4
                                ? 2
                                : 0,
                            order: 10 - i,
                            isMuted: false,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void main() {
  testWidgets(
    'bottom dock keeps the active extension during sidebar resizing',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      theme.bottomShortcuts = [
        BottomTabIds.contacts,
        BottomTabIds.moments,
        BottomTabIds.channels,
      ];
      theme.wideShortcuts = [BottomTabIds.readLater, BottomTabIds.settings];
      final dock = NavoSidebarDock(
        active: BottomTabIds.settings,
        unread: 120,
        onSelect: (_) {},
        onEdit: () {},
        onClearUnread: () {},
      );
      for (final (width, scale) in [
        (432.0, 1.0),
        (272.0, 2.0),
        (312.0, 1.3),
        (432.0, 1.0),
      ]) {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 700),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(width: width, child: dock),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = tester.widget<NavoGlassBottomBar>(
          find.byType(NavoGlassBottomBar),
        );
        expect(bar.tabs, hasLength(width == 432 ? 6 : 5));
        expect(bar.tabs[bar.selectedIndex].semanticLabel, 'Settings');
        expect(
          tester.getSize(find.byType(NavoSidebarDock)).height,
          lessThanOrEqualTo(76),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('reply and draft survive real chat search, resize and back', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 820);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'glassTint.v1': 50,
      'chatWallpaperId': 'navoFusion',
    });
    final prefs = await SharedPreferences.getInstance();
    if (_output.isNotEmpty) {
      await tester.runAsync(() async {
        final loader = FontLoader('NavoPreview');
        loader.addFont(
          File(
            '/System/Library/Fonts/SFNS.ttf',
          ).readAsBytes().then(ByteData.sublistView),
        );
        await loader.load();
        final manifest =
            jsonDecode(await rootBundle.loadString('FontManifest.json'))
                as List;
        for (final entry in manifest) {
          final font = FontLoader(entry['family'] as String);
          for (final asset in entry['fonts'] as List) {
            font.addFont(rootBundle.load(asset['asset'] as String));
          }
          await font.load();
        }
      });
    }
    final vm = PageModel(
      conversationQuery: (query, client, timeout) async => {'@type': 'ok'},
    )..peerTitle = 'Saturday Ride';
    final key = GlobalKey();
    final detailKey = GlobalKey();
    final size = ValueNotifier(1440.0);
    String? selected;
    const dark = bool.fromEnvironment('NAVO_UI_PREVIEW_DARK');
    final palette = (dark ? AppColors.dark : AppColors.light).withAccent(
      AppTheme.brand,
    );
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        Theme(
          data: navoComponentTheme(
            ThemeData(
              colorScheme: navoColorScheme(
                palette,
                dark ? Brightness.dark : Brightness.light,
              ),
              fontFamily: _output.isEmpty ? null : 'NavoPreview',
              extensions: [palette],
              scaffoldBackgroundColor: palette.background,
            ),
          ),
          child: RepaintBoundary(
            key: key,
            child: ValueListenableBuilder<double>(
              valueListenable: size,
              child: ChatView(
                chatId: 1,
                title: 'Saturday Ride',
                keepProvidedTitle: true,
                modelFactory: () => vm,
              ),
              builder: (context, w, child) => AppChromeLayoutScope(
                split: w >= 840,
                inspector: w >= 1280,
                child: Material(
                  color: palette.background,
                  child: Row(
                    children: [
                      if (w >= 840)
                        SizedBox(
                          width: w < 1000 ? 320 : 380,
                          child: MediaQuery(
                            data: MediaQuery.of(
                              context,
                            ).copyWith(size: Size(w < 1000 ? 320 : 380, 820)),
                            child: Column(
                              children: [
                                const Expanded(child: _ListFixture()),
                                NavoSidebarDock(
                                  active: 'messages',
                                  unread: 5,
                                  onSelect: (id) => selected = id,
                                  onEdit: () {},
                                  onClearUnread: () {},
                                ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(
                        key: const ValueKey('detail'),
                        width: w - (w >= 840 ? (w < 1000 ? 320 : 380) : 0),
                        child: RepaintBoundary(key: detailKey, child: child),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _seed(vm);
    await tester.pumpAndSettle();
    final dock = find.byType(NavoSidebarDock);
    expect(tester.getBottomLeft(dock).dy, 820);
    await tester.tapAt(tester.getTopLeft(dock) + const Offset(36, 34));
    await tester.pumpAndSettle();
    expect(selected, 'messages');
    await tester.tap(find.byKey(const ValueKey('sidebar-dock-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(selected, 'settings');
    final bubble = find.byType(MessageBubble).last;
    expect(
      tester
          .widget<SwipeReply>(
            find
                .descendant(of: bubble, matching: find.byType(SwipeReply))
                .first,
          )
          .onReply,
      isNotNull,
    );
    await tester.drag(
      find.descendant(of: bubble, matching: find.byType(SwipeReply)).first,
      const Offset(-132, 0),
    );
    await tester.pumpAndSettle();
    final reply = vm.replyTo;
    expect(reply, isNotNull);
    final editor = find.descendant(
      of: find.byType(ChatWorkspace),
      matching: find.byType(TextField),
    );
    await tester.enterText(editor, 'I’ll bring coffee too.');
    await tester.pumpAndSettle();
    final fieldState = tester.state(editor);
    Future<void> findInChat(LogicalKeyboardKey modifier) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoTextField), findsOneWidget);
      expect(
        tester
            .widget<CupertinoTextField>(find.byType(CupertinoTextField))
            .focusNode!
            .hasFocus,
        isTrue,
      );
    }

    if (Platform.isMacOS) {
      Future<void> nativeFind() async {
        const codec = StandardMethodCodec();
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'navo/chat_find',
          codec.encodeMethodCall(const MethodCall('find')),
          (reply) {
            expect(codec.decodeEnvelope(reply!), isTrue);
          },
        );
        await tester.pumpAndSettle();
        expect(find.byType(ChatSearchView), findsOneWidget);
      }

      await nativeFind();
      await nativeFind();
    }
    await findInChat(LogicalKeyboardKey.metaLeft);
    await findInChat(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ChatSearchView), findsNothing);
    expect(vm.replyTo?.id, reply?.id);
    await tester.tap(editor);
    await tester.pumpAndSettle();
    await findInChat(LogicalKeyboardKey.controlLeft);
    await tester.tap(editor);
    await tester.pumpAndSettle();
    Future<void> capture(
      GlobalKey target,
      String name, {
      double scale = 1,
    }) async {
      if (_output.isEmpty) return;
      final boundary =
          target.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: scale);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(_output).create(recursive: true);
        await File(
          '$_output/navo-$name.png',
        ).writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
    }

    final theme = tester.element(dock).read<ThemeController>();
    Axis folderAxis() =>
        tester.widget<ChatFolderTabs>(find.byType(ChatFolderTabs)).axis;
    expect(folderAxis(), Axis.vertical);
    final selection = tester.widget<TextField>(editor).controller!.selection;
    await capture(key, 'workspace');
    for (final mode in GlassPerformanceMode.values) {
      theme.glassPerformanceMode = mode;
      await tester.pumpAndSettle();
      expect(theme.glassTint, 50);
      expect(tester.state(editor), same(fieldState));
      expect(tester.widget<TextField>(editor).controller!.selection, selection);
      expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);
      await capture(key, mode.name);
      theme.chatFolderTabsPlacement = ChatFolderTabsPlacement.top;
      await tester.pumpAndSettle();
      expect(folderAxis(), Axis.horizontal);
      await capture(key, '${mode.name}-top');
      theme.chatFolderTabsPlacement = ChatFolderTabsPlacement.side;
      await tester.pumpAndSettle();
      expect(folderAxis(), Axis.vertical);
    }
    theme.glassPerformanceMode = GlassPerformanceMode.effects;
    for (final w in [910.0, 390.0, 1440.0]) {
      size.value = w;
      await tester.pumpAndSettle();
      if (w == 390) {
        await capture(detailKey, 'compact', scale: 2);
        if (_output.isNotEmpty) {
          for (final mode in GlassPerformanceMode.values) {
            theme.glassPerformanceMode = mode;
            await tester.pumpAndSettle();
            await capture(detailKey, '${mode.name}-compact', scale: 2);
          }
        }
      } else {
        expect(folderAxis(), Axis.vertical);
        expect(tester.getBottomLeft(dock).dy, 820);
      }
      expect(tester.state(editor), same(fieldState));
      expect(vm.replyTo?.id, reply?.id);
      expect(
        tester.widget<TextField>(editor).controller!.text,
        'I’ll bring coffee too.',
      );
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ChatSearchView), findsNothing);
    expect(vm.wasDisposed, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
