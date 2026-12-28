import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navo/app/bottom_tab_destinations.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/auth/auth_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('OS launch URLs never become internal page routes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final auth = AuthManager();
    addTearDown(auth.dispose);
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    for (final url in [
      'https://t.me/example/123',
      'tg://resolve?domain=example',
      'navo://open?entry=example',
    ]) {
      tester.platformDispatcher.defaultRouteNameTestValue = url;
      final session = NavoRouter.create(
        accountSlot: 0,
        auth: auth,
        prefs: prefs,
      );
      try {
        final router = session.router;
        final location = router.routeInformationProvider.value.uri;
        expect(
          router.configuration.findMatch(location).error,
          isNull,
          reason: url,
        );
        expect(location.toString(), const MessagesRouteData().location);
      } finally {
        NavoRouter.detach(session);
        session.dispose();
      }
    }
  });

  test('cross-account notification leaves navigation owned by target', () {
    expect(NavoRouter.notificationRequiresAccountSwitch(3, 7), isTrue);
    expect(NavoRouter.notificationRequiresAccountSwitch(null, 7), isTrue);
    expect(NavoRouter.notificationRequiresAccountSwitch(7, 7), isFalse);
    final source = File('lib/app/navo_router.dart').readAsStringSync();
    expect(
      source,
      contains('openChatGlobally(target, accountSlot: accountSlot)'),
    );
    expect(source, isNot(contains('notificationReturnAccountSlot')));
    expect(source, isNot(contains('returnFromNotification')));
  });

  test('typed app and branch locations are stable', () {
    expect(const SplashRouteData().location, '/splash');
    expect(const OnboardingRouteData().location, '/onboarding');
    expect(const TermsRouteData().location, '/terms');
    expect(const LoginRouteData().location, '/login');
    expect(
      const LoginPageRouteData(entryId: 'proxy').location,
      '/login/page/proxy',
    );
    expect(
      const LoginAccountRestoreRouteData().location,
      '/login/account-restore',
    );
    expect(const LoginProxyRouteData().location, '/login/proxy');
    expect(const LoginCountryRouteData().location, '/login/country');
    expect(
      const LoginApiCredentialsRouteData().location,
      '/login/api-credentials',
    );
    expect(const MessagesRouteData().location, '/app/messages');
    expect(const ChannelsRouteData().location, '/app/channels');
    expect(const ContactsRouteData().location, '/app/contacts');
    expect(const MomentsRouteData().location, '/app/moments');
    expect(const ReadLaterRouteData().location, '/app/read-later');
    expect(const WorkMemoryRouteData().location, '/app/work-memory');
    expect(const SettingsRouteData().location, '/app/settings');
    expect(const ArchivedRouteData().location, '/app/archived');
    expect(const SavedRouteData().location, '/app/saved');
    expect(const AiClientRouteData().location, '/app/ai');
  });

  test('static router branch order is independent from visible shortcuts', () {
    expect(BottomTabIds.branchOrder, <String>[
      BottomTabIds.messages,
      BottomTabIds.channels,
      BottomTabIds.contacts,
      BottomTabIds.moments,
      BottomTabIds.readLater,
      BottomTabIds.workMemory,
      BottomTabIds.settings,
      BottomTabIds.archived,
      BottomTabIds.saved,
      BottomTabIds.aiClient,
    ]);
    for (var index = 0; index < BottomTabIds.branchOrder.length; index++) {
      final id = BottomTabIds.branchOrder[index];
      expect(BottomTabIds.branchIndexOf(id), index, reason: id);
      expect(BottomTabIds.branchIdAt(index), id, reason: '$index');
    }
    expect(BottomTabIds.branchIndexOf(BottomTabIds.aiSearch), 5);
    expect(BottomTabIds.branchIdAt(-1), isNull);
    expect(BottomTabIds.branchIdAt(99), isNull);

    // Exact drawer regression: Settings is a real branch even when it isn't a
    // pinned shortcut. It has no visible dock index; it must never fall back
    // to the last shortcut (Moments in the default configuration).
    const defaultVisible = <String>[
      BottomTabIds.messages,
      BottomTabIds.contacts,
      BottomTabIds.moments,
    ];
    expect(
      BottomTabIds.visibleIndexOf(BottomTabIds.settings, defaultVisible),
      -1,
    );
    expect(BottomTabIds.branchIndexOf(BottomTabIds.settings), 6);
  });

  test('every static branch id maps to its canonical typed location', () {
    final locations = <String, String>{
      BottomTabIds.messages: const MessagesRouteData().location,
      BottomTabIds.channels: const ChannelsRouteData().location,
      BottomTabIds.contacts: const ContactsRouteData().location,
      BottomTabIds.moments: const MomentsRouteData().location,
      BottomTabIds.readLater: const ReadLaterRouteData().location,
      BottomTabIds.workMemory: const WorkMemoryRouteData().location,
      BottomTabIds.settings: const SettingsRouteData().location,
      BottomTabIds.archived: const ArchivedRouteData().location,
      BottomTabIds.saved: const SavedRouteData().location,
      BottomTabIds.aiClient: const AiClientRouteData().location,
    };
    expect(locations.keys, orderedEquals(BottomTabIds.branchOrder));
    expect(locations[BottomTabIds.settings], '/app/settings');
    expect(locations[BottomTabIds.moments], '/app/moments');

    final shell = $appRoutes.whereType<StatefulShellRoute>().single;
    final generatedBranchPaths = <String>[
      for (final branch in shell.branches)
        (branch.routes.single as GoRoute).path,
    ];
    expect(
      generatedBranchPaths,
      orderedEquals(locations.values),
      reason: 'Typed route declaration order must match branchOrder',
    );
  });

  test('mobile branch chrome is derived from canonical router location', () {
    expect(
      NavoRouter.isBranchRoot(
        BottomTabIds.messages,
        Uri.parse('/app/messages'),
      ),
      isTrue,
    );
    expect(
      NavoRouter.isBranchRoot(
        BottomTabIds.messages,
        Uri.parse('/app/messages?filter=unread'),
      ),
      isTrue,
    );
    expect(
      NavoRouter.isBranchRoot(
        BottomTabIds.messages,
        Uri.parse('/app/messages/page/global-search'),
      ),
      isFalse,
    );
    expect(
      NavoRouter.isBranchRoot(
        BottomTabIds.messages,
        Uri.parse('/app/messages/chat/42'),
      ),
      isFalse,
    );
    expect(
      NavoRouter.isBranchRoot(
        BottomTabIds.settings,
        Uri.parse('/app/settings'),
      ),
      isTrue,
    );
    expect(
      NavoRouter.isBranchRoot(
        BottomTabIds.settings,
        Uri.parse('/app/settings/page/privacy'),
      ),
      isFalse,
    );
  });

  test('visible navigation snapshots preserve imperative chat identity', () {
    final chat = VisibleNavigationSnapshot.fromUri(
      Uri.parse('/app/messages/chat/22?message-id=91&thread-id=7'),
    );
    expect(chat.kind, VisibleNavigationKind.chat);
    expect(chat.branch, BottomTabIds.messages);
    expect(chat.chatId, 22);
    expect(chat.messageId, 91);
    expect(chat.threadId, 7);
    expect(chat.matchesChat(22, 7), isTrue);
    expect(chat.matchesChat(22, 8), isFalse);

    final search = VisibleNavigationSnapshot.fromUri(
      Uri.parse('/app/messages/chat/22/search/p4?thread-id=7'),
    );
    expect(search.kind, VisibleNavigationKind.chatPage);
    expect(search.chatId, 22);
    expect(search.entryId, 'p4');
    expect(search.matchesChat(22, 7), isFalse);

    final pushedChat = VisibleNavigationSnapshot.fromRouteSettings(
      const RouteSettings(
        name: 'chat/:chatId',
        arguments: <String, String>{'chatId': '44', 'message-id': '101'},
      ),
    );
    expect(pushedChat?.kind, VisibleNavigationKind.chat);
    expect(pushedChat?.chatId, 44);
    expect(pushedChat?.messageId, 101);

    final contextual = VisibleNavigationSnapshot.fromRouteSettings(
      const RouteSettings(
        name: 'profile',
        arguments: <String, String>{'chatId': '44'},
      ),
    );
    expect(contextual?.kind, VisibleNavigationKind.chatPage);
  });

  test(
    'desktop list selection collapses imperative detail before deduping',
    () {
      final source = File('lib/app/navo_router.dart').readAsStringSync();
      final openChat = source.substring(
        source.indexOf('static void openChat('),
        source.indexOf('static Future<T?> pushPage<T>'),
      );
      final splitSelection = openChat.indexOf(
        'if (fromChatList && usesSplitLayout(context))',
      );
      final sameDestination = openChat.indexOf('current == destination');
      expect(splitSelection, greaterThanOrEqualTo(0));
      expect(sameDestination, greaterThan(splitSelection));
      expect(openChat, contains('router.go(route.location)'));
      final routeGo = openChat.indexOf('router.go(route.location)');
      final visibleSync = openChat.indexOf(
        '_recordVisibleLocation(session, destination)',
      );
      expect(visibleSync, greaterThan(routeGo));
    },
  );

  test(
    'same-chat notification waits for the mounted viewport before routing',
    () {
      final source = File('lib/app/navo_router.dart').readAsStringSync();
      final openTarget = source.substring(
        source.indexOf(
          'static Future<NotificationOpenResult> openNotificationTarget',
        ),
        source.indexOf('static void openMessagesGlobally'),
      );
      final sameChat = openTarget.indexOf(
        'visibleNavigation.value.matchesChat',
      );
      final routeTarget = openTarget.indexOf('openChatGlobally(target');
      expect(sameChat, greaterThanOrEqualTo(0));
      expect(openTarget, contains('NotificationViewports.match'));
      expect(openTarget, contains('NotificationViewportMatchState.ready'));
      expect(routeTarget, greaterThan(sameChat));
    },
  );

  test('mobile roots never receive desktop split-detail callbacks', () {
    final source = File('lib/app/navo_router.dart').readAsStringSync();
    final root = source.substring(source.indexOf('class RouterBranchRoot'));
    expect(root, contains('onOpenDetail: null'));
    expect(
      root,
      isNot(
        contains(
          'onOpenDetail: (page) => unawaited(NavoRouter.pushPage(context, page))',
        ),
      ),
    );
  });

  test('login utilities remain inside the authentication route tree', () {
    final login = $appRoutes.whereType<GoRoute>().singleWhere(
      (route) => route.path == '/login',
    );
    expect(
      login.routes.whereType<GoRoute>().map((route) => route.path),
      containsAll(<String>[
        'account-restore',
        'proxy',
        'country',
        'api-credentials',
        'page/:entryId',
      ]),
    );
    final source = File('lib/app/navo_router.dart').readAsStringSync();
    expect(source, contains('LoginPageRouteData(entryId: entry.id)'));
    expect(
      source,
      contains("_isAtOrBelow(path, const LoginRouteData().location)"),
    );
    expect(source, contains('No scoped page route is registered below'));
  });

  test('authentication redirect preserves login child pages', () {
    expect(
      NavoRouter.redirectLocation(
        path: '/login/page/account-restore',
        onboardingSeen: true,
        termsAccepted: true,
        authStep: const AuthWaitPhoneNumber(),
      ),
      isNull,
    );
    expect(
      NavoRouter.redirectLocation(
        path: '/app/messages',
        onboardingSeen: true,
        termsAccepted: true,
        authStep: const AuthWaitPhoneNumber(),
      ),
      '/login',
    );
    expect(
      NavoRouter.redirectLocation(
        path: '/login/page/proxy',
        onboardingSeen: true,
        termsAccepted: true,
        authStep: const AuthReady(),
      ),
      '/app/messages',
    );
  });

  test('ephemeral page store creates unique entries and clears singletons', () {
    final store = EphemeralPageStore(7);
    final first = store.add(
      const SizedBox.shrink(),
      fullscreenDialog: false,
      scope: BottomTabIds.messages,
      singletonKey: 'search',
    );
    final second = store.add(
      const SizedBox.shrink(),
      fullscreenDialog: true,
      scope: BottomTabIds.messages,
    );
    expect(first.id, isNot(second.id));
    expect(first.generation, 7);
    expect(store[first.id], same(first));
    expect(
      store.singletonId(scope: BottomTabIds.messages, key: 'search'),
      first.id,
    );
    expect(
      store.singletonId(scope: BottomTabIds.contacts, key: 'search'),
      isNull,
      reason: 'a hidden branch must not consume another branch navigation',
    );
    store.remove(first.id);
    expect(store[first.id], isNull);
    expect(
      store.singletonId(scope: BottomTabIds.messages, key: 'search'),
      isNull,
    );
  });

  test('the same tool singleton can be opened from independent branches', () {
    final store = EphemeralPageStore(11);
    final messages = store.add(
      const SizedBox.shrink(),
      fullscreenDialog: false,
      scope: BottomTabIds.messages,
      singletonKey: 'drawer-settings',
    );
    final contacts = store.add(
      const SizedBox.shrink(),
      fullscreenDialog: false,
      scope: BottomTabIds.contacts,
      singletonKey: 'drawer-settings',
    );

    expect(messages.id, isNot(contacts.id));
    expect(
      store.singletonId(scope: BottomTabIds.messages, key: 'drawer-settings'),
      messages.id,
    );
    expect(
      store.singletonId(scope: BottomTabIds.contacts, key: 'drawer-settings'),
      contacts.id,
    );
  });

  test('a retained hidden singleton cannot lock future navigation', () {
    final store = EphemeralPageStore(12);
    final hidden = store.add(
      const SizedBox.shrink(),
      fullscreenDialog: false,
      scope: BottomTabIds.messages,
      singletonKey: 'drawer-settings',
    );

    expect(
      NavoRouter.isEphemeralEntryCurrent(
        Uri.parse('/app/messages/page/${hidden.id}'),
        hidden.id,
      ),
      isTrue,
    );
    expect(
      NavoRouter.isEphemeralEntryCurrent(Uri.parse('/app/messages'), hidden.id),
      isFalse,
    );

    store.releaseSingleton(
      scope: BottomTabIds.messages,
      key: 'drawer-settings',
    );
    final reopened = store.add(
      const SizedBox.shrink(),
      fullscreenDialog: false,
      scope: BottomTabIds.messages,
      singletonKey: 'drawer-settings',
    );

    expect(store[hidden.id], same(hidden));
    expect(reopened.id, isNot(hidden.id));
    expect(
      store.singletonId(scope: BottomTabIds.messages, key: 'drawer-settings'),
      reopened.id,
    );
    store.remove(hidden.id);
    expect(
      store.singletonId(scope: BottomTabIds.messages, key: 'drawer-settings'),
      reopened.id,
      reason: 'popping the old branch history must not unlock the new page',
    );
  });

  test('missing transient payload returns to its owning route', () {
    final missingPayloadLocations = <String, String>{
      '/login/page/account-restore': '/login',
      '/app/messages/page/global-search': '/app/messages',
      '/app/messages/chat/42/media/gallery?message-id=7':
          '/app/messages/chat/42?message-id=7',
      '/app/channels/page/create': '/app/channels',
      '/app/contacts/page/add': '/app/contacts',
      '/app/moments/page/compose': '/app/moments',
      '/app/read-later/page/search': '/app/read-later',
      '/app/work-memory/page/search': '/app/work-memory',
      '/app/settings/page/privacy': '/app/settings',
      '/app/archived/page/search': '/app/archived',
      '/app/saved/page/search': '/app/saved',
    };
    for (final entry in missingPayloadLocations.entries) {
      expect(
        NavoRouter.transientFallbackLocation(
          Uri.parse(entry.key),
          hasEntry: false,
        ),
        entry.value,
        reason: entry.key,
      );
    }
    expect(
      NavoRouter.transientFallbackLocation(
        Uri.parse('/app/messages/page/global-search'),
        hasEntry: true,
      ),
      isNull,
    );
    expect(
      NavoRouter.transientFallbackLocation(
        Uri.parse('/app/unknown/page/x'),
        hasEntry: false,
      ),
      isNull,
    );
  });

  test('desktop saved messages detail is owned by its branch route', () {
    final router = File('lib/app/navo_router.dart').readAsStringSync();
    final saved = File(
      'lib/chats/saved_messages_tab_root.dart',
    ).readAsStringSync();
    expect(router, contains('return const SavedMessagesTabRoot();'));
    expect(saved, isNot(contains('_openDetailIfNeeded')));
    expect(saved, isNot(contains('_openedDetail')));
  });

  test('account drawer delegates pushes and never switches shell branches', () {
    final profile = File('lib/profile/profile_view.dart').readAsStringSync();
    final shell = File('lib/app/main_tab_view.dart').readAsStringSync();
    expect(profile, contains('required this.onOpenPage'));
    expect(profile, contains('required this.onOpenUser'));
    expect(profile, isNot(contains('_preferSplitDetail')));
    expect(profile, isNot(contains('SavedRouteData().go(context)')));
    expect(profile, isNot(contains('ReadLaterRouteData().go(context)')));
    expect(profile, isNot(contains('SettingsRouteData().go(context)')));
    expect(shell, contains('onOpenPage: (page, {pageKey})'));
    expect(shell, contains('onOpenUser: (userId, name)'));
  });

  test('contextual pushes use the visible top-route snapshot', () {
    final source = File('lib/app/navo_router.dart').readAsStringSync();
    final pushPage = source.substring(
      source.indexOf('static Future<T?> pushPage<T>'),
      source.indexOf('static SharedPreferences get prefs'),
    );
    expect(pushPage, contains('final uri = _visibleUri(session)'));
    expect(pushPage, isNot(contains('routeInformationProvider.value.uri')));
    expect(pushPage, isNot(contains('GoRouterState.of(context)')));
    expect(pushPage, contains('return router.push<T>'));
  });

  test('every branch root and child has a transient-page scope', () {
    final roots = <String, String>{
      BottomTabIds.messages: const MessagesRouteData().location,
      BottomTabIds.channels: const ChannelsRouteData().location,
      BottomTabIds.contacts: const ContactsRouteData().location,
      BottomTabIds.moments: const MomentsRouteData().location,
      BottomTabIds.readLater: const ReadLaterRouteData().location,
      BottomTabIds.workMemory: const WorkMemoryRouteData().location,
      BottomTabIds.settings: const SettingsRouteData().location,
      BottomTabIds.archived: const ArchivedRouteData().location,
      BottomTabIds.saved: const SavedRouteData().location,
      BottomTabIds.aiClient: const AiClientRouteData().location,
    };
    for (final entry in roots.entries) {
      expect(NavoRouter.pageScopeForPath(entry.value), entry.key);
      expect(
        NavoRouter.pageScopeForPath('${entry.value}/page/child'),
        entry.key,
      );
    }
    expect(NavoRouter.pageScopeForPath('/login'), 'login');
    expect(NavoRouter.pageScopeForPath('/login/page/proxy'), 'login');
    expect(NavoRouter.pageScopeForPath('/app/messages-extra'), isNull);
    expect(NavoRouter.pageScopeForPath('/unknown'), isNull);
  });

  test('mobile bottom chrome has no mirrored navigator depth state', () {
    final shell = File('lib/app/main_tab_view.dart').readAsStringSync();
    final visibility = File(
      'lib/components/drawer_controller.dart',
    ).readAsStringSync();
    expect(shell, contains('widget.isBranchRoot'));
    expect(shell, isNot(contains('visibility.depth(')));
    expect(visibility, isNot(contains('class TabDepthObserver')));
    expect(visibility, isNot(contains('setDepth(')));
  });

  test('chat location round-trips all serializable positioning fields', () {
    final location = const ChatRouteData(
      chatId: -1001234567890,
      messageId: 42,
      threadId: 7,
      title: '测试 & channel',
    ).location;
    final uri = Uri.parse(location);
    expect(uri.path, '/app/messages/chat/-1001234567890');
    expect(uri.queryParameters['message-id'], '42');
    expect(uri.queryParameters['thread-id'], '7');
    expect(uri.queryParameters['title'], '测试 & channel');
  });

  test('chat mode and inspector pages remain canonical chat routes', () {
    final chat = const ChatRouteData(
      chatId: 9,
      threadId: 7,
      directMessagesTopic: true,
      forumTopicsMode: true,
    ).location;
    expect(chat, contains('/app/messages/chat/9'));
    expect(Uri.parse(chat).queryParameters['thread-id'], '7');
    expect(Uri.parse(chat).queryParameters['direct-messages-topic'], 'true');
    expect(
      const ChatPageRouteData(
        chatId: 9,
        threadId: 7,
        directMessagesTopic: true,
        forumTopicsMode: true,
        pageKind: 'profile',
        entryId: 'peer',
      ).location,
      '/app/messages/chat/9/profile/peer?thread-id=7&direct-messages-topic=true&forum-topics-mode=true',
    );
  });

  test('generated routes contain no Widget extra casts', () {
    final generated = File('lib/app/navo_router.g.dart').readAsStringSync();
    expect(generated, isNot(contains('state.extra')));
    expect(generated, isNot(contains(r'$extra')));
  });

  test('user profiles use serializable IDs in global and chat paths', () {
    expect(
      const UserProfileRouteData(userId: 42, name: 'Ada').location,
      '/app/contacts/profile/42?name=Ada',
    );
    expect(
      const ChatUserProfileRouteData(
        chatId: 9,
        threadId: 7,
        userId: 42,
      ).location,
      '/app/messages/chat/9/profile/user/42?thread-id=7',
    );
  });

  test('chat profile keeps the target chat in the canonical path', () {
    expect(
      const ChatInfoRouteData(chatId: -1009, title: 'Group').location,
      '/app/messages/chat/-1009/profile?title=Group',
    );
  });

  test('user profile carries the conversation ID for folder membership', () {
    final uri = Uri.parse(
      const ChatUserProfileRouteData(
        chatId: -2000001001,
        userId: 42,
        folderChatId: -2000001001,
      ).location,
    );
    expect(uri.path, '/app/messages/chat/-2000001001/profile/user/42');
    expect(uri.queryParameters['folder-chat-id'], '-2000001001');
  });

  test('transient utility pages remain inside their owning branch', () {
    expect(
      const SettingsPageRouteData(entryId: 'privacy').location,
      '/app/settings/page/privacy',
    );
    expect(
      const MomentsPageRouteData(entryId: 'comments').location,
      '/app/moments/page/comments',
    );
  });

  test('legacy navigation dispatchers are removed', () {
    for (final path in <String>[
      'lib/app/route_coordinator.dart',
      'lib/app/conversation_inspector.dart',
      'lib/app/bottom_tab_router.dart',
      'lib/app/chat_deep_link_controller.dart',
    ]) {
      expect(File(path).existsSync(), isFalse, reason: path);
    }
  });

  test('macOS main window deterministically registers multi-window channel', () {
    final runner = File(
      'macos/Runner/MainFlutterWindow.swift',
    ).readAsStringSync();
    final plugin = File(
      'packages/desktop_multi_window/macos/Classes/FlutterMultiWindowPlugin.swift',
    ).readAsStringSync();
    expect(runner, contains('FlutterMultiWindowPlugin.attachMainWindow('));
    final explicitAttach = runner.indexOf(
      'FlutterMultiWindowPlugin.attachMainWindow(',
    );
    final generatedRegistration = runner.indexOf(
      'RegisterGeneratedPlugins(registry: flutterViewController)',
    );
    expect(generatedRegistration, greaterThan(explicitAttach));
    expect(runner, contains('forPlugin: "NavoDesktopMultiWindowMain"'));
    expect(
      runner.substring(explicitAttach, generatedRegistration),
      isNot(contains('forPlugin: "FlutterMultiWindowPlugin"')),
    );
    expect(plugin, contains('public static func attachMainWindow('));
    final attachBody = plugin.substring(
      plugin.indexOf('func AttachWindow('),
      plugin.indexOf('func CreateWindow('),
    );
    expect(attachBody, isNot(contains('notifyWindowsChanged()')));
  });

  test('production page navigation does not bypass go_router', () {
    final offenders = <String>[];
    final directPush = RegExp(
      r'Navigator(?:\.of\([^\n]+\))?\.(?:push|pushReplacement|pushAndRemoveUntil)',
    );
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('navo_router.g.dart') ||
          entity.path.endsWith('glass_popup_menu.dart') ||
          entity.path.endsWith('overlay_frame.dart')) {
        continue;
      }
      if (directPush.hasMatch(entity.readAsStringSync())) {
        offenders.add(entity.path);
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('transient navigation uses account-owned unique entry identities', () {
    final source = File('lib/app/navo_router.dart').readAsStringSync();
    expect(source, contains('final entry = session.pages.add('));
    expect(source, contains('router.push<T>(location).whenComplete'));
    expect(source, isNot(contains('_pageIdentity(page)')));
    expect(source, isNot(contains('extra: payload')));
  });
}
