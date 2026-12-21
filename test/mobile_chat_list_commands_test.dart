import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/app/bottom_tab_destinations.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/chats/chat_folder_tabs.dart';
import 'package:navo/chats/chat_list_view.dart';
import 'package:navo/chats/search_view.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'conversation_chat_page_test.dart' show conversationTestHost;

void main() {
  for (final split in [false, true]) {
    testWidgets(
      'folders and search ignore old hidden flags (split: $split)',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'showChatFolderFilter': false,
          'showChatListSearch': false,
        });
        final prefs = await SharedPreferences.getInstance();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(split ? 320 : 390, 844);
        addTearDown(tester.view.reset);
        Widget? detail;
        await tester.pumpWidget(
          conversationTestHost(
            prefs,
            AppChromeLayoutScope(
              split: split,
              child: Theme(
                data: ThemeData(extensions: [AppColors.light]),
                child: Scaffold(
                  body: ChatListView(onOpenDetail: (page) => detail = page),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final tabs = tester.widget<ChatFolderTabs>(find.byType(ChatFolderTabs));
        expect(tabs.axis, split ? Axis.vertical : Axis.horizontal);
        await tester.tap(find.byIcon(HeroAppIcons.magnifyingGlass.data));
        expect((detail as SearchView).initialTab, SearchViewTab.chats);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      '$platform routed list receives shell commands without rebuild',
      (tester) async {
        final controller = ChatListController();
        addTearDown(controller.dispose);
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        late ChatListView list;
        var builds = 0;
        await tester.pumpWidget(
          InheritedProvider<ChatListController>.value(
            value: controller,
            child: MaterialApp(
              theme: ThemeData(platform: platform),
              home: Builder(
                builder: (context) {
                  builds++;
                  // Exercise the actual router branch factory without starting
                  // TDLib/network services in the constructed chat list.
                  list =
                      const RouterBranchRoot(
                            tabId: BottomTabIds.messages,
                          ).buildPhoneContent(context)
                          as ChatListView;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        expect(list.controller, same(controller));
        expect(list.onChatSelected, isNotNull);
        final initialBuilds = builds;
        final requests = <int>[];
        list.controller!.addListener(() {
          requests.add(list.controller!.toggleFirstUnreadRequests);
        });
        controller.toggleFirstUnreadOrTop(mayHaveUnread: true);
        controller.toggleFirstUnreadOrTop(mayHaveUnread: true);
        await tester.pump();
        expect(requests, [1, 2]);
        expect(list.controller!.toggleRequestMayHaveUnread, isTrue);
        expect(builds, initialBuilds);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
