import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/app/main_tab_view.dart';
import 'package:navo/chat/chat_search_view.dart';
import 'package:navo/chat/chat_view.dart';
import 'package:navo/chat/chat_workspace.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/swipe_reply.dart';
import 'package:navo/chats/chat_row_view.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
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
    );
  }
}

void main() {
  testWidgets('reply and draft survive real chat search, resize and back', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 820);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'glassPreset.v2': 'powerSave',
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
    final palette = AppColors.light.withAccent(AppTheme.brand);
    await tester.pumpWidget(
      conversationTestHost(
        prefs,
        Theme(
          data: ThemeData(
            fontFamily: _output.isEmpty ? null : 'NavoPreview',
            extensions: [palette],
            scaffoldBackgroundColor: palette.background,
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
                      if (w >= 1000)
                        SizedBox(
                          width: 80,
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: NavoWideRail(
                              active: 'messages',
                              unread: 5,
                              onSelect: (id) => selected = id,
                              onEdit: () {},
                              onClearUnread: () {},
                            ),
                          ),
                        ),
                      if (w >= 840)
                        const SizedBox(width: 336, child: _ListFixture()),
                      SizedBox(
                        key: const ValueKey('detail'),
                        width: w - (w >= 1000 ? 80 : 0) - (w >= 840 ? 336 : 0),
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
    await tester.tap(find.byKey(const ValueKey('rail-messages')));
    await tester.pumpAndSettle();
    expect(selected, 'messages');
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
    final result = ChatWorkspace.show(
      tester.element(bubble),
      ChatPanel.search,
      (close) => ChatSearchView(
        chatId: 1,
        title: 'Saturday Ride',
        onInspectorClose: close,
      ),
    );
    expect(result, isNotNull);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoTextField), findsOneWidget);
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

    await capture(key, 'workspace');
    for (final w in [910.0, 390.0, 1440.0]) {
      size.value = w;
      await tester.pumpAndSettle();
      if (w == 390) await capture(detailKey, 'compact', scale: 2);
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
