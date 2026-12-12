import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/main_tab_navigation_controller.dart';
import 'package:navo/chat/chat_composer_controller.dart';
import 'package:navo/chat/chat_view_ui_controller.dart';
import 'package:navo/chats/chat_list_ui_controller.dart';
import 'package:navo/chats/search_ui_controller.dart';
import 'package:navo/components/drawer_controller.dart';
import 'package:navo/profile/profile_detail_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('MainTabNavigationController only owns shell presentation state', () {
    final nav = MainTabNavigationController();
    var notified = 0;
    nav.addListener(() => notified++);

    nav.setSidebarWidth(360);
    nav.setVideoSplitFraction(0.5);
    expect(nav.sidebarWidth, 360);
    expect(nav.videoSplitFraction, 0.5);
    expect(notified, greaterThan(0));
  });

  test('ChatComposerController coalesces panel and recording state', () {
    final composer = ChatComposerController();
    var notified = 0;
    composer.addListener(() => notified++);

    composer.setPanel(ComposerPanel.mediaPicker);
    composer.setRecording(true);
    composer.setElapsed(0.1);
    composer.setElapsed(0.1);

    expect(composer.panel, ComposerPanel.mediaPicker);
    expect(composer.recording, isTrue);
    expect(composer.elapsed, 0.1);
    expect(notified, 3);
  });

  test('ChatViewUiController publishes chrome state', () {
    final ui = ChatViewUiController();
    var notified = 0;
    ui.addListener(() => notified++);
    var highlightNotified = 0, jumpNotified = 0;
    ui.highlightRevision.addListener(() => highlightNotified++);
    ui.jumpRevision.addListener(() => jumpNotified++);

    ui.setHighlightMessageId(12);
    ui.setReactionExpanded(true);
    ui.setShowJumpDown(true);

    expect(ui.highlightMessageId, 12);
    expect(ui.reactionExpanded, isTrue);
    expect(ui.showJumpDown, isTrue);
    expect(notified, 1);
    expect(highlightNotified, 1);
    expect(jumpNotified, 1);
    ui.dispose();
  });

  test('ChatListUiController isolates list chrome', () {
    final ui = ChatListUiController();
    ui.setProxyEnabled(true);
    ui.setOpenSwipeChat(7);
    expect(ui.proxyEnabled, isTrue);
    expect(ui.openSwipeChat, 7);
  });

  test('SearchUiController keeps query and tab', () {
    final ui = SearchUiController();
    ui.setQuery('navo');
    ui.setTabIndex(2);
    expect(ui.query, 'navo');
    expect(ui.tabIndex, 2);
  });

  test('ProfileDetailController update and replace notify once', () {
    final controller = ProfileDetailController();
    var notified = 0;
    controller.addListener(() => notified++);

    controller.update((it) {
      it.name = 'Ada';
      it.loading = false;
    });
    expect(controller.name, 'Ada');
    expect(controller.loading, isFalse);

    final next = ProfileDetailController()
      ..name = 'Grace'
      ..isPinned = true;
    controller.replace(next);
    expect(controller.name, 'Grace');
    expect(controller.isPinned, isTrue);
    expect(notified, 2);
  });

  test('DrawerController remains reusable after closing', () {
    final drawer = DrawerController();

    drawer.open();
    expect(drawer.isOpen, isTrue);
    drawer.close();
    expect(drawer.isOpen, isFalse);
    drawer.open();
    expect(drawer.isOpen, isTrue);

    drawer.dispose();
  });
}
