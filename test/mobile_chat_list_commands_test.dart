import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/app/bottom_tab_destinations.dart';
import 'package:navo/chats/chat_list_view.dart';
import 'package:provider/provider.dart';

void main() {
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
