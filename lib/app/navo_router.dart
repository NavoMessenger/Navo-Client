import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_manager.dart';
import '../auth/country_picker.dart';
import '../auth/login_view.dart';
import '../auth/terms_sheet.dart';
import '../chat/chat_info_view.dart';
import '../chat/chat_view.dart';
import '../chats/chat_list_view.dart';
import '../chats/saved_messages_tab_root.dart';
import '../components/navo_glass_components.dart' show NavoGlassButton;
import '../config/telemetry_config.dart';
import '../notifications/notification_message_target.dart';
import '../notifications/notification_open_intent.dart';
import '../notifications/notification_viewport.dart';
import '../onboarding/onboarding_gate.dart';
import '../onboarding/onboarding_view.dart';
import '../platform/prefs_migration.dart';
import '../profile/profile_detail_view.dart';
import '../settings/account_backup_view.dart';
import '../settings/api_credentials_view.dart';
import '../settings/app_lock_controller.dart';
import '../settings/proxy_view.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'app_navigator.dart';
import 'app_review_prompt.dart';
import 'bottom_tab_destinations.dart';
import 'bounded_branch_navigator.dart';
import 'build_phase_safe_value_notifier.dart';
import 'chat_open_request.dart';
import 'content_view.dart';
import 'main_tab_view.dart';
import 'memory_budget_controller.dart';
import 'split_layout.dart';
import 'startup_trace.dart';
import 'transition_coordinator.dart';

part 'navo_router.g.dart';

/// Canonical, serializable navigation target used by links, notifications and
/// every feature that opens a Telegram conversation.
class NavoChatTarget {
  const NavoChatTarget({
    required this.chatId,
    this.title = '',
    this.messageId,
    this.threadId,
    this.chat,
    this.seedMessage,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
  });

  final int chatId;
  final String title;
  final int? messageId;
  final int? threadId;
  final ChatSummary? chat;
  final ChatMessage? seedMessage;
  final bool keepProvidedTitle;
  final bool directMessagesTopic;
  final bool? forumTopicsMode;
  final bool? topicRailVertical;
}

class EphemeralPageEntry {
  const EphemeralPageEntry({
    required this.id,
    required this.child,
    required this.fullscreenDialog,
    required this.generation,
    required this.scope,
    this.singletonKey,
  });

  final String id;
  final Widget child;
  final bool fullscreenDialog;
  final int generation;
  final String scope;
  final String? singletonKey;
}

class EphemeralPageStore {
  EphemeralPageStore(this.generation);

  final int generation;
  final Map<String, EphemeralPageEntry> _entries = {};
  final Map<String, String> _singletons = {};
  int _nextId = 0;

  EphemeralPageEntry add(
    Widget child, {
    required bool fullscreenDialog,
    required String scope,
    String? singletonKey,
  }) {
    final id = 'p$generation-${++_nextId}';
    final entry = EphemeralPageEntry(
      id: id,
      child: child,
      fullscreenDialog: fullscreenDialog,
      generation: generation,
      scope: scope,
      singletonKey: singletonKey,
    );
    _entries[id] = entry;
    if (singletonKey != null) {
      _singletons[_singletonIdentity(scope, singletonKey)] = id;
    }
    return entry;
  }

  EphemeralPageEntry? operator [](String id) => _entries[id];

  String? singletonId({required String scope, required String key}) =>
      _singletons[_singletonIdentity(scope, key)];

  /// Stops an existing entry from owning future singleton opens without
  /// deleting the entry itself. The old route may still be retained in a
  /// StatefulShellRoute branch and must remain buildable until that route is
  /// actually popped.
  void releaseSingleton({required String scope, required String key}) {
    _singletons.remove(_singletonIdentity(scope, key));
  }

  void remove(String id) {
    final entry = _entries.remove(id);
    final singletonKey = entry?.singletonKey;
    if (entry != null && singletonKey != null) {
      final identity = _singletonIdentity(entry.scope, singletonKey);
      if (_singletons[identity] == id) _singletons.remove(identity);
    }
  }

  void clear() {
    _entries.clear();
    _singletons.clear();
  }

  static String _singletonIdentity(String scope, String key) => '$scope::$key';
}

class AccountRouterSession {
  AccountRouterSession._({required this.accountSlot, required this.generation})
    : pages = EphemeralPageStore(generation),
      visibleNavigation =
          BuildPhaseSafeValueNotifier<VisibleNavigationSnapshot>(
            VisibleNavigationSnapshot.fromUri(
              Uri.parse(const MessagesRouteData().location),
            ),
          ) {
    branchNavigation[BottomTabIds.messages] = visibleNavigation.value;
  }

  final int accountSlot;
  final int generation;
  final EphemeralPageStore pages;
  final BuildPhaseSafeValueNotifier<VisibleNavigationSnapshot>
  visibleNavigation;
  final Map<String, VisibleNavigationSnapshot> branchNavigation = {};
  final Map<String, NavoChatTarget> chatSeeds = {};
  late final GoRouter router;
  bool _disposed = false;

  bool get isCurrent => !_disposed && identical(NavoRouter.activeSession, this);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    pages.clear();
    chatSeeds.clear();
    branchNavigation.clear();
    visibleNavigation.dispose();
    router.dispose();
  }
}

enum VisibleNavigationKind { branchRoot, chat, transient, chatPage, other }

@immutable
class VisibleNavigationSnapshot {
  const VisibleNavigationSnapshot({
    required this.location,
    required this.kind,
    this.branch,
    this.chatId,
    this.threadId,
    this.messageId,
    this.entryId,
  });

  factory VisibleNavigationSnapshot.fromUri(Uri uri) {
    final segments = uri.pathSegments;
    if (segments.length >= 2 && segments[0] == 'app') {
      final branch = segments[1];
      if (branch == BottomTabIds.messages &&
          segments.length >= 4 &&
          segments[2] == 'chat') {
        final chatId = int.tryParse(segments[3]);
        final nested = segments.length > 4;
        return VisibleNavigationSnapshot(
          location: uri,
          kind: nested
              ? VisibleNavigationKind.chatPage
              : VisibleNavigationKind.chat,
          branch: branch,
          chatId: chatId,
          threadId: int.tryParse(uri.queryParameters['thread-id'] ?? ''),
          messageId: int.tryParse(uri.queryParameters['message-id'] ?? ''),
          entryId: nested ? segments.last : null,
        );
      }
      final transient = segments.length >= 4 && segments[2] == 'page';
      return VisibleNavigationSnapshot(
        location: uri,
        kind: transient
            ? VisibleNavigationKind.transient
            : segments.length == 2
            ? VisibleNavigationKind.branchRoot
            : VisibleNavigationKind.other,
        branch: branch,
        entryId: transient ? segments[3] : null,
      );
    }
    return VisibleNavigationSnapshot(
      location: uri,
      kind: VisibleNavigationKind.other,
    );
  }

  static VisibleNavigationSnapshot? fromRouteSettings(RouteSettings settings) {
    final name = settings.name;
    if (name != null && name.startsWith('/')) {
      return VisibleNavigationSnapshot.fromUri(Uri.parse(name));
    }
    final arguments = settings.arguments;
    if (arguments is! Map) return null;
    final chatId = int.tryParse(arguments['chatId']?.toString() ?? '');
    if (chatId == null) return null;
    final query = <String, String>{};
    for (final key in <String>['message-id', 'thread-id']) {
      final value = arguments[key];
      if (value != null) query[key] = value.toString();
    }
    final nested = name != null && name.isNotEmpty && name != 'chat/:chatId';
    return VisibleNavigationSnapshot.fromUri(
      Uri(
        path: nested
            ? '/app/messages/chat/$chatId/contextual'
            : '/app/messages/chat/$chatId',
        queryParameters: query.isEmpty ? null : query,
      ),
    );
  }

  final Uri location;
  final VisibleNavigationKind kind;
  final String? branch;
  final int? chatId;
  final int? threadId;
  final int? messageId;
  final String? entryId;

  bool matchesChat(int chat, int? thread) =>
      kind == VisibleNavigationKind.chat &&
      chatId == chat &&
      (threadId ?? 0) == (thread ?? 0);
}

class PendingNavigationIntent {
  const PendingNavigationIntent({
    required this.accountSlot,
    required this.target,
  });

  final int accountSlot;
  final NavoChatTarget target;
}

abstract final class NavoRouter {
  static const termsAcceptedKey = 'navo.terms.accepted.v2';
  static SharedPreferences? _prefs;
  static AccountRouterSession? _activeSession;
  static AuthManager? _auth;
  static PendingNavigationIntent? _pendingChat;
  static int? _pendingMessagesAccountSlot;
  static int? _activeAccountSlot;
  static int _generation = 0;
  static bool _notificationPending = false;
  static void Function(int slot)? _accountSwitcher;

  static void bindAccountSwitcher(void Function(int slot) switcher) {
    _accountSwitcher = switcher;
  }

  static bool notificationRequiresAccountSwitch(
    int? sourceSlot,
    int targetSlot,
  ) => sourceSlot != targetSlot;

  static void cancelNotificationTarget() {
    if (_notificationPending) {
      _pendingChat = null;
      _pendingMessagesAccountSlot = null;
      _notificationPending = false;
    }
    NotificationViewports.cancelNavigation();
  }

  static AccountRouterSession create({
    required int accountSlot,
    required AuthManager auth,
    required SharedPreferences prefs,
    List<NavigatorObserver> observers = const <NavigatorObserver>[],
  }) {
    _prefs = prefs;
    _activeAccountSlot = accountSlot;

    if (!identical(_auth, auth)) {
      _auth?.removeListener(_drainPendingChat);
      _auth = auth..addListener(_drainPendingChat);
    }
    final generation = ++_generation;
    final session = AccountRouterSession._(
      accountSlot: accountSlot,
      generation: generation,
    );
    final router = GoRouter(
      navigatorKey: appNavigatorKeyForAccount(accountSlot),
      routes: $appRoutes,
      initialLocation: const MessagesRouteData().location,
      // OS URLs belong to app_links, even if an engine already has a launch URL.
      overridePlatformDefaultLocation: true,
      refreshListenable: auth,
      observers: observers,
      errorPageBuilder: (context, state) {
        StartupTrace.shared.recordRoute(state.uri.path, error: true);
        return MaterialPage<void>(
          key: state.pageKey,
          child: const _NavoRouteErrorView(),
        );
      },
      redirect: (context, state) {
        if (generation != _generation) return null;
        final segments = state.uri.pathSegments;
        final entryId = segments.isEmpty ? '' : segments.last;
        final transientFallback = transientFallbackLocation(
          state.uri,
          hasEntry: session.pages[entryId] != null,
        );
        if (transientFallback != null) {
          StartupTrace.shared.recordRoute(transientFallback);
          return transientFallback;
        }
        final path = state.uri.path;
        final onboardingSeen =
            PrefsMigration.getBool(prefs, OnboardingGate.seenKey) ?? false;
        final termsAccepted =
            PrefsMigration.getBool(prefs, termsAcceptedKey) ?? false;
        final redirect = redirectLocation(
          path: path,
          onboardingSeen: onboardingSeen,
          termsAccepted: termsAccepted,
          authStep: auth.step,
        );
        StartupTrace.shared.recordRoute(redirect ?? path);
        return redirect;
      },
    );
    session.router = router;
    _activeSession = session;
    WidgetsBinding.instance.addPostFrameCallback((_) => _drainPendingChat());
    return session;
  }

  static AccountRouterSession? get activeSession => _activeSession;

  static ValueNotifier<VisibleNavigationSnapshot>? get visibleNavigation =>
      _activeSession?.visibleNavigation;

  static VisibleNavigationSnapshot? get visibleNavigationSnapshot =>
      _activeSession?.visibleNavigation.value;

  static Uri _visibleUri(AccountRouterSession session) =>
      session.visibleNavigation.value.location;

  static void _recordVisibleSnapshot(
    AccountRouterSession session,
    VisibleNavigationSnapshot snapshot,
  ) {
    if (!session.isCurrent || !identical(_activeSession, session)) return;
    final branch = snapshot.branch;
    if (branch != null) session.branchNavigation[branch] = snapshot;
    session.visibleNavigation.setValue(
      snapshot,
      shouldCommit: () => session.isCurrent,
    );
  }

  static void _recordVisibleLocation(
    AccountRouterSession session,
    Uri location,
  ) => _recordVisibleSnapshot(
    session,
    VisibleNavigationSnapshot.fromUri(location),
  );

  static void _recordVisibleRoute(RouteSettings settings) {
    final session = _activeSession;
    if (session == null || !session.isCurrent) return;
    final snapshot = VisibleNavigationSnapshot.fromRouteSettings(settings);
    if (snapshot == null) return;
    _recordVisibleSnapshot(session, snapshot);
  }

  /// Restores the last observed top route when a stateful-shell branch is
  /// shown again. Switching an offstage branch on screen does not itself
  /// produce a Navigator push/pop callback, so the observer alone cannot tell
  /// which retained stack is now visible.
  static void activateVisibleBranch(String branch) {
    final session = _activeSession;
    if (session == null || !session.isCurrent) return;
    final snapshot = session.branchNavigation[branch];
    if (snapshot != null) {
      session.visibleNavigation.setValue(
        snapshot,
        shouldCommit: () => session.isCurrent,
      );
      return;
    }
    final location = _branchRootLocation(branch);
    if (location == null) return;
    final root = VisibleNavigationSnapshot.fromUri(Uri.parse(location));
    _recordVisibleSnapshot(session, root);
  }

  static bool _isAtOrBelow(String path, String root) =>
      path == root || path.startsWith('$root/');

  /// Returns the serializable parent of an in-memory-only page whose payload
  /// was lost during restoration, hot reload or route reparsing.
  static String? transientFallbackLocation(Uri uri, {required bool hasEntry}) {
    final segments = uri.pathSegments;
    if (segments.length == 3 &&
        segments[0] == 'login' &&
        segments[1] == 'page') {
      return hasEntry ? null : const LoginRouteData().location;
    }
    if (segments.length == 4 && segments[0] == 'app' && segments[2] == 'page') {
      final parent = '/app/${segments[1]}';
      return hasEntry || pageScopeForPath(parent) == null ? null : parent;
    }
    if (segments.length == 6 &&
        segments[0] == 'app' &&
        segments[1] == 'messages' &&
        segments[2] == 'chat') {
      return hasEntry ? null : _removeTrailingPathSegments(uri, 2);
    }
    return null;
  }

  /// Pure redirect policy shared by runtime navigation and route tests.
  static String? redirectLocation({
    required String path,
    required bool onboardingSeen,
    required bool termsAccepted,
    required AuthStep authStep,
  }) {
    if (!onboardingSeen) {
      return path == const OnboardingRouteData().location
          ? null
          : const OnboardingRouteData().location;
    }
    if (!termsAccepted) {
      return path == const TermsRouteData().location
          ? null
          : const TermsRouteData().location;
    }
    if (authStep is AuthInitializing || authStep is AuthLoggingOut) {
      return path == const SplashRouteData().location
          ? null
          : const SplashRouteData().location;
    }
    if (authStep is! AuthReady) {
      return _isAtOrBelow(path, const LoginRouteData().location)
          ? null
          : const LoginRouteData().location;
    }
    if (path == const SplashRouteData().location ||
        _isAtOrBelow(path, const LoginRouteData().location) ||
        path == const OnboardingRouteData().location ||
        path == const TermsRouteData().location ||
        path == '/') {
      return const MessagesRouteData().location;
    }
    return null;
  }

  /// Whether [uri] is exactly the root of [tabId]'s stateful-shell branch.
  ///
  /// Mobile chrome must follow the router's canonical location instead of a
  /// second, observer-maintained depth counter. Query parameters do not create
  /// a child page, while every nested path does.
  static bool isBranchRoot(String tabId, Uri uri) {
    final location = _branchRootLocation(tabId);
    return location != null && uri.path == location;
  }

  static String? _branchRootLocation(String tabId) => switch (tabId) {
    BottomTabIds.messages => const MessagesRouteData().location,
    BottomTabIds.channels => const ChannelsRouteData().location,
    BottomTabIds.contacts => const ContactsRouteData().location,
    BottomTabIds.moments => const MomentsRouteData().location,
    BottomTabIds.readLater => const ReadLaterRouteData().location,
    BottomTabIds.workMemory ||
    BottomTabIds.aiSearch => const WorkMemoryRouteData().location,
    BottomTabIds.settings => const SettingsRouteData().location,
    BottomTabIds.archived => const ArchivedRouteData().location,
    BottomTabIds.saved => const SavedRouteData().location,
    BottomTabIds.aiClient => const AiClientRouteData().location,
    _ => null,
  };

  /// Classifies every location that can own a transient page. This table is
  /// deliberately built from typed root locations so branch roots and their
  /// descendants cannot drift apart in [pushPage].
  static String? pageScopeForPath(String path) {
    if (_isAtOrBelow(path, const MessagesRouteData().location)) {
      return BottomTabIds.messages;
    }
    if (_isAtOrBelow(path, const ChannelsRouteData().location)) {
      return BottomTabIds.channels;
    }
    if (_isAtOrBelow(path, const ContactsRouteData().location)) {
      return BottomTabIds.contacts;
    }
    if (_isAtOrBelow(path, const MomentsRouteData().location)) {
      return BottomTabIds.moments;
    }
    if (_isAtOrBelow(path, const ReadLaterRouteData().location)) {
      return BottomTabIds.readLater;
    }
    if (_isAtOrBelow(path, const WorkMemoryRouteData().location)) {
      return BottomTabIds.workMemory;
    }
    if (_isAtOrBelow(path, const SettingsRouteData().location)) {
      return BottomTabIds.settings;
    }
    if (_isAtOrBelow(path, const ArchivedRouteData().location)) {
      return BottomTabIds.archived;
    }
    if (_isAtOrBelow(path, const SavedRouteData().location)) {
      return BottomTabIds.saved;
    }
    if (_isAtOrBelow(path, const AiClientRouteData().location)) {
      return BottomTabIds.aiClient;
    }
    if (_isAtOrBelow(path, const LoginRouteData().location)) return 'login';
    return null;
  }

  static void detach(AccountRouterSession session) {
    if (identical(_activeSession, session)) {
      _activeSession = null;
      _activeAccountSlot = null;
      _auth?.removeListener(_drainPendingChat);
      _auth = null;
    }
  }

  static void refresh() => _activeSession?.router.refresh();

  static void _drainPendingChat() {
    final session = _activeSession;
    final router = session?.router;
    if (session == null ||
        router == null ||
        _auth?.step is! AuthReady ||
        AppLockController.shared.locked ||
        AppLockController.shared.decoyMode) {
      return;
    }
    if (_pendingMessagesAccountSlot == _activeAccountSlot) {
      _pendingMessagesAccountSlot = null;
      _pendingChat = null;
      router.go(const MessagesRouteData().location);
      return;
    }
    final pending = _pendingChat;
    if (pending == null || pending.accountSlot != _activeAccountSlot) return;
    final target = pending.target;
    _pendingChat = null;
    _rememberChatTarget(session, target);
    final location = ChatRouteData(
      chatId: target.chatId,
      messageId: target.messageId,
      threadId: target.threadId,
      title: target.title.isEmpty ? null : target.title,
      keepProvidedTitle: target.keepProvidedTitle,
      directMessagesTopic: target.directMessagesTopic,
      forumTopicsMode: target.forumTopicsMode,
      topicRailVertical: target.topicRailVertical,
    ).location;
    if (_visibleUri(session) != Uri.parse(location)) {
      unawaited(router.push<void>(location));
    }
  }

  static void openChatGlobally(NavoChatTarget target, {int? accountSlot}) {
    _pendingMessagesAccountSlot = null;
    _pendingChat = PendingNavigationIntent(
      accountSlot: accountSlot ?? TdClient.shared.activeSlot,
      target: target,
    );
    _drainPendingChat();
  }

  /// Returns only after the visible conversation has acknowledged the target.
  /// Calling router.go alone is not successful notification consumption.
  static Future<NotificationOpenResult> openNotificationTarget(
    NavoChatTarget target, {
    required int accountSlot,
    required bool Function() current,
  }) async {
    final messageId = target.messageId;
    if (!current() ||
        !hasExactNotificationMessageTarget(
          chatId: target.chatId,
          messageId: messageId,
        )) {
      return NotificationOpenResult.invalidTarget;
    }
    final exactMessageId = messageId!;
    final sourceRouter = _activeSession?.router;
    if (sourceRouter == null) return NotificationOpenResult.transientFailure;
    final sourceSession = _activeSession!;
    final sourceLocation = _visibleUri(sourceSession).toString();
    final sourceAccountSlot = _activeAccountSlot;
    _notificationPending = true;
    try {
      // When the target conversation is already visible, do the same in-place
      // anchored jump used by global search. Rebuilding the route here can race
      // foreground resume and land on the wrong message window.
      if (_activeAccountSlot == accountSlot &&
          sourceSession.visibleNavigation.value.matchesChat(
            target.chatId,
            target.threadId,
          )) {
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (current() && DateTime.now().isBefore(deadline)) {
          final match = NotificationViewports.match(
            accountSlot,
            target.chatId,
            target.threadId,
          );
          if (match.state == NotificationViewportMatchState.ready) {
            final landed = await match.viewport!.locate(exactMessageId);
            return current() ? landed : NotificationOpenResult.cancelled;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        return current()
            ? NotificationOpenResult.transientFailure
            : NotificationOpenResult.cancelled;
      }
      if (notificationRequiresAccountSwitch(sourceAccountSlot, accountSlot)) {
        _accountSwitcher?.call(accountSlot);
      }
      // The destination account becomes the navigation owner. Its router is
      // created at the messages root before this chat is pushed, so Back must
      // naturally return to this account's chat list instead of switching to
      // whichever account happened to be visible when the notification was tapped.
      openChatGlobally(target, accountSlot: accountSlot);
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (current() && DateTime.now().isBefore(deadline)) {
        if (_activeAccountSlot == accountSlot &&
            _auth?.step is AuthReady &&
            !AppLockController.shared.locked &&
            !AppLockController.shared.decoyMode) {
          final match = NotificationViewports.match(
            accountSlot,
            target.chatId,
            target.threadId,
          );
          final view = match.viewport;
          if (match.state == NotificationViewportMatchState.ready &&
              view != null) {
            final result = await view.locate(exactMessageId);
            if (!current()) return NotificationOpenResult.cancelled;
            if (result.isTerminal) {
              _pendingChat = null;
              if (sourceAccountSlot != null &&
                  sourceAccountSlot != accountSlot) {
                _accountSwitcher?.call(sourceAccountSlot);
                final rollbackDeadline = DateTime.now().add(
                  const Duration(seconds: 2),
                );
                while (_activeAccountSlot != sourceAccountSlot &&
                    DateTime.now().isBefore(rollbackDeadline)) {
                  await Future<void>.delayed(const Duration(milliseconds: 50));
                }
              }
              _activeSession?.router.go(sourceLocation);
            }
            if (result == NotificationOpenResult.landedExactly &&
                !view.visible()) {
              return NotificationOpenResult.cancelled;
            }
            return result;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return current()
          ? NotificationOpenResult.transientFailure
          : NotificationOpenResult.cancelled;
    } finally {
      _notificationPending = false;
    }
  }

  static void openMessagesGlobally({required int accountSlot}) {
    _pendingChat = null;
    _pendingMessagesAccountSlot = accountSlot;
    _drainPendingChat();
  }

  static void updatePendingChatTitle({
    required int chatId,
    required String title,
    int? accountSlot,
  }) {
    final pending = _pendingChat;
    final target = pending?.target;
    if (target == null ||
        target.chatId != chatId ||
        (accountSlot != null && pending?.accountSlot != accountSlot) ||
        title.isEmpty) {
      return;
    }
    _pendingChat = PendingNavigationIntent(
      accountSlot: pending!.accountSlot,
      target: NavoChatTarget(
        chatId: target.chatId,
        title: title,
        messageId: target.messageId,
        threadId: target.threadId,
        chat: target.chat,
        seedMessage: target.seedMessage,
        keepProvidedTitle: target.keepProvidedTitle,
        directMessagesTopic: target.directMessagesTopic,
        forumTopicsMode: target.forumTopicsMode,
        topicRailVertical: target.topicRailVertical,
      ),
    );
  }

  static void openChatRequest(
    BuildContext context,
    ChatOpenRequest request, {
    bool replace = false,
  }) {
    openChat(
      context,
      NavoChatTarget(
        chatId: request.chatId,
        title: request.title,
        messageId: request.targetMessageId,
        threadId: request.threadId,
        chat: request.chat,
        seedMessage: request.seedMessage,
        keepProvidedTitle: request.keepProvidedTitle,
        directMessagesTopic: request.directMessagesTopic,
        forumTopicsMode: request.forumTopicsMode,
        topicRailVertical: request.topicRailVertical,
      ),
      replace: replace,
    );
  }

  static void openChatById(
    BuildContext context, {
    required int chatId,
    required String title,
    int? messageId,
    int? threadId,
    ChatSummary? chat,
    ChatMessage? seedMessage,
    bool replace = false,
    bool keepProvidedTitle = false,
    bool directMessagesTopic = false,
    bool? forumTopicsMode,
    bool? topicRailVertical,
  }) {
    openChat(
      context,
      NavoChatTarget(
        chatId: chatId,
        title: title,
        messageId: messageId,
        threadId: threadId,
        chat: chat,
        seedMessage: seedMessage,
        keepProvidedTitle: keepProvidedTitle,
        directMessagesTopic: directMessagesTopic,
        forumTopicsMode: forumTopicsMode,
        topicRailVertical: topicRailVertical,
      ),
      replace: replace,
    );
  }

  static void openPage(BuildContext context, Widget page) {
    unawaited(pushPage<void>(context, page));
  }

  static Future<void> openUserProfile(
    BuildContext context, {
    required int userId,
    String? name,
    int? folderChatId,
  }) {
    final session = _sessionFor(context);
    if (session == null) return Future<void>.value();
    final router = session.router;
    final uri = _visibleUri(session);
    final segments = uri.pathSegments;
    final chatId =
        segments.length >= 4 &&
            segments[0] == 'app' &&
            segments[1] == 'messages' &&
            segments[2] == 'chat'
        ? int.tryParse(segments[3])
        : null;
    if (chatId != null) {
      final state = _chatTargetFromUri(uri, chatId: chatId);
      final route = ChatUserProfileRouteData(
        chatId: chatId,
        messageId: state.messageId,
        threadId: state.threadId,
        title: state.title.isEmpty ? null : state.title,
        keepProvidedTitle: state.keepProvidedTitle,
        directMessagesTopic: state.directMessagesTopic,
        forumTopicsMode: state.forumTopicsMode,
        topicRailVertical: state.topicRailVertical,
        userId: userId,
        name: name,
        folderChatId: folderChatId,
      );
      return router.push<void>(route.location);
    }
    return pushPage<void>(
      context,
      ProfileDetailView(
        userId: userId,
        name: name ?? '',
        folderChatId: folderChatId,
      ),
    );
  }

  static Future<T?> openChatInfo<T>(
    BuildContext context, {
    required int chatId,
    required String title,
  }) {
    final session = _sessionFor(context);
    if (session == null) return Future<T?>.value();
    final router = session.router;
    final current = _visibleUri(session);
    final target = _chatTargetFromUri(
      current,
      chatId: chatId,
    ).copyWithTitle(title);
    return router.push<T>(
      ChatInfoRouteData(
        chatId: chatId,
        messageId: target.messageId,
        threadId: target.threadId,
        title: target.title.isEmpty ? null : target.title,
        keepProvidedTitle: target.keepProvidedTitle,
        directMessagesTopic: target.directMessagesTopic,
        forumTopicsMode: target.forumTopicsMode,
        topicRailVertical: target.topicRailVertical,
      ).location,
    );
  }

  static void openChat(
    BuildContext context,
    NavoChatTarget target, {
    bool replace = false,
    bool fromChatList = false,
  }) {
    final route = ChatRouteData(
      chatId: target.chatId,
      messageId: target.messageId,
      threadId: target.threadId,
      keepProvidedTitle: target.keepProvidedTitle,
      directMessagesTopic: target.directMessagesTopic,
      forumTopicsMode: target.forumTopicsMode,
      topicRailVertical: target.topicRailVertical,
    );
    final session = _sessionFor(context);
    if (session == null) return;
    final router = session.router;
    _rememberChatTarget(session, target);
    final current = _visibleUri(session);
    final destination = Uri.parse(route.location);
    if (fromChatList && usesSplitLayout(context)) {
      // A desktop list selection owns the detail pane. It must collapse any
      // imperative Search -> Chat stack even when go_router's base URI already
      // equals the requested chat. Switching between two ChatRouteData pages
      // can update go_router in place without a Navigator top-route callback,
      // so publish the destination explicitly for the sidebar selection.
      router.go(route.location);
      _recordVisibleLocation(session, destination);
    } else if (current == destination) {
      return;
    } else if (replace) {
      router.pushReplacement<void>(route.location);
    } else {
      unawaited(router.push<void>(route.location));
    }
  }

  static Future<T?> pushPage<T>(
    BuildContext context,
    Widget page, {
    String? pageKey,
    bool fullscreenDialog = false,
  }) => _pushPage<T>(context, page, fullscreenDialog: fullscreenDialog);

  /// Opens a menu/tool destination at most once while that exact route is
  /// visible. Inactive StatefulShellRoute histories must never block a new
  /// open in the active branch. Result-returning editors and pickers must use
  /// [pushPage].
  static Future<void> openSingletonPage(
    BuildContext context,
    Widget page, {
    required String singletonKey,
    bool fullscreenDialog = false,
  }) => _pushPage<void>(
    context,
    page,
    fullscreenDialog: fullscreenDialog,
    singletonKey: singletonKey,
  );

  static Future<T?> _pushPage<T>(
    BuildContext context,
    Widget page, {
    required bool fullscreenDialog,
    String? singletonKey,
  }) {
    final session = _sessionFor(context);
    if (session == null || !session.isCurrent) {
      return Future<T?>.error(
        StateError('The page belongs to an inactive account router session'),
      );
    }
    // Drawers, global overlays and split chrome live above the active branch's
    // Navigator. Use the app-owned top-route snapshot: go_router's public URI
    // deliberately excludes imperative pushes and may still name the page
    // underneath the one the user can actually see.
    final router = session.router;
    final uri = _visibleUri(session);
    final path = uri.path;
    final scope = pageScopeForPath(path);
    if (scope == null) {
      return Future<T?>.error(
        StateError('No scoped page route is registered below $path'),
      );
    }
    if (singletonKey != null) {
      final existingId = session.pages.singletonId(
        scope: scope,
        key: singletonKey,
      );
      if (existingId != null) {
        // A singleton is a visible-route guarantee, not a lifetime lock. A
        // StatefulShellRoute deliberately keeps inactive branch stacks alive;
        // treating an entry retained there as visible made drawer and header
        // tools stop responding after a tab switch.
        if (isEphemeralEntryCurrent(uri, existingId)) {
          return Future<T?>.value();
        }
        session.pages.releaseSingleton(scope: scope, key: singletonKey);
      }
    }
    final entry = session.pages.add(
      page,
      fullscreenDialog: fullscreenDialog,
      scope: scope,
      singletonKey: singletonKey,
    );
    final segments = uri.pathSegments;
    final chatId =
        segments.length >= 4 &&
            segments[0] == 'app' &&
            segments[1] == 'messages' &&
            segments[2] == 'chat'
        ? int.tryParse(segments[3])
        : null;
    final GoRouteData? route =
        path.startsWith('${const MessagesRouteData().location}/chat/') &&
            chatId != null
        ? ChatPageRouteData(
            chatId: chatId,
            messageId: int.tryParse(uri.queryParameters['message-id'] ?? ''),
            threadId: int.tryParse(uri.queryParameters['thread-id'] ?? ''),
            pageKind: _chatPageKind(page),
            title: uri.queryParameters['title'],
            keepProvidedTitle:
                uri.queryParameters['keep-provided-title'] == 'true',
            directMessagesTopic:
                uri.queryParameters['direct-messages-topic'] == 'true',
            forumTopicsMode: _parseNullableBool(
              uri.queryParameters['forum-topics-mode'],
            ),
            topicRailVertical: _parseNullableBool(
              uri.queryParameters['topic-rail-vertical'],
            ),
            entryId: entry.id,
          )
        : switch (scope) {
            BottomTabIds.messages => TransientPageRouteData(entryId: entry.id),
            BottomTabIds.channels => ChannelsPageRouteData(entryId: entry.id),
            BottomTabIds.contacts => ContactsPageRouteData(entryId: entry.id),
            BottomTabIds.moments => MomentsPageRouteData(entryId: entry.id),
            BottomTabIds.readLater => ReadLaterPageRouteData(entryId: entry.id),
            BottomTabIds.workMemory => WorkMemoryPageRouteData(
              entryId: entry.id,
            ),
            BottomTabIds.settings => SettingsPageRouteData(entryId: entry.id),
            BottomTabIds.archived => ArchivedPageRouteData(entryId: entry.id),
            BottomTabIds.saved => SavedPageRouteData(entryId: entry.id),
            BottomTabIds.aiClient => AiClientPageRouteData(entryId: entry.id),
            'login' => LoginPageRouteData(entryId: entry.id),
            _ => null,
          };
    if (route == null) {
      session.pages.remove(entry.id);
      return Future<T?>.error(
        StateError('No scoped page route is registered below $path'),
      );
    }
    final location = route.location;
    return router.push<T>(location).whenComplete(() {
      session.pages.remove(entry.id);
    });
  }

  static AccountRouterSession? _sessionFor(BuildContext context) {
    final session = _activeSession;
    if (session == null || !session.isCurrent) return null;
    try {
      return identical(GoRouter.of(context), session.router) ? session : null;
    } catch (_) {
      return null;
    }
  }

  static void backFromChat(BuildContext context) {
    final session = _sessionFor(context) ?? _activeSession;
    final router = session?.router;
    if (router == null) return;
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(const MessagesRouteData().location);
    }
  }

  static bool isEphemeralEntryCurrent(Uri uri, String entryId) =>
      uri.pathSegments.isNotEmpty && uri.pathSegments.last == entryId;

  static EphemeralPageEntry? ephemeralEntry(
    BuildContext context,
    String entryId,
  ) => _sessionFor(context)?.pages[entryId];

  static String _chatSeedKey(int chatId, int? messageId, int? threadId) =>
      '$chatId:${messageId ?? 0}:${threadId ?? 0}';

  static void _rememberChatTarget(
    AccountRouterSession session,
    NavoChatTarget target,
  ) {
    final key = _chatSeedKey(target.chatId, target.messageId, target.threadId);
    if (!session.chatSeeds.containsKey(key) &&
        session.chatSeeds.length >= 128) {
      session.chatSeeds.remove(session.chatSeeds.keys.first);
    }
    session.chatSeeds[key] = target;
  }

  static NavoChatTarget? chatSeed(
    BuildContext context, {
    required int chatId,
    int? messageId,
    int? threadId,
  }) => _sessionFor(
    context,
  )?.chatSeeds[_chatSeedKey(chatId, messageId, threadId)];

  static NavoChatTarget _chatTargetFromUri(Uri uri, {required int chatId}) =>
      NavoChatTarget(
        chatId: chatId,
        title: uri.queryParameters['title'] ?? '',
        messageId: int.tryParse(uri.queryParameters['message-id'] ?? ''),
        threadId: int.tryParse(uri.queryParameters['thread-id'] ?? ''),
        keepProvidedTitle: uri.queryParameters['keep-provided-title'] == 'true',
        directMessagesTopic:
            uri.queryParameters['direct-messages-topic'] == 'true',
        forumTopicsMode: _parseNullableBool(
          uri.queryParameters['forum-topics-mode'],
        ),
        topicRailVertical: _parseNullableBool(
          uri.queryParameters['topic-rail-vertical'],
        ),
      );

  static SharedPreferences get prefs {
    final value = _prefs;
    assert(value != null, 'NavoRouter has not been created');
    return value!;
  }

  static String _chatPageKind(Widget page) {
    final name = page.runtimeType.toString().toLowerCase();
    if (name.contains('profile') || name.contains('chatinfo')) return 'profile';
    if (name.contains('media') || name.contains('gallery')) return 'media';
    if (name.contains('search')) return 'search';
    if (name.contains('member') || name.contains('people')) return 'members';
    if (name.contains('admin') || name.contains('management')) return 'admin';
    return 'page';
  }
}

String _pageCategory(Widget? page) {
  while (page is glass.GlassPage) {
    page = page.child;
  }
  final type = page.runtimeType.toString().toLowerCase();
  if (type.contains('profile') || type.contains('chatinfo')) return 'profile';
  if (type.contains('media') ||
      type.contains('gallery') ||
      type.contains('imageviewer') ||
      type.contains('videoplayer'))
    return 'media';
  if (type.contains('settings')) return 'settings';
  return 'other';
}

bool? _parseNullableBool(String? value) => switch (value) {
  'true' => true,
  'false' => false,
  _ => null,
};

extension on NavoChatTarget {
  NavoChatTarget copyWithTitle(String value) => NavoChatTarget(
    chatId: chatId,
    title: value.isEmpty ? title : value,
    messageId: messageId,
    threadId: threadId,
    chat: chat,
    seedMessage: seedMessage,
    keepProvidedTitle: keepProvidedTitle,
    directMessagesTopic: directMessagesTopic,
    forumTopicsMode: forumTopicsMode,
    topicRailVertical: topicRailVertical,
  );
}

@TypedGoRoute<SplashRouteData>(path: '/splash')
class SplashRouteData extends GoRouteData with $SplashRouteData {
  const SplashRouteData();

  @override
  Widget build(BuildContext context, GoRouterState state) => const SplashView();
}

@TypedGoRoute<OnboardingRouteData>(path: '/onboarding')
class OnboardingRouteData extends GoRouteData with $OnboardingRouteData {
  const OnboardingRouteData();

  @override
  Widget build(BuildContext context, GoRouterState state) => OnboardingView(
    onFinished: () async {
      await NavoRouter.prefs.setBool(OnboardingGate.seenKey, true);
      NavoRouter.refresh();
    },
  );
}

@TypedGoRoute<TermsRouteData>(path: '/terms')
class TermsRouteData extends GoRouteData with $TermsRouteData {
  const TermsRouteData();

  @override
  Widget build(BuildContext context, GoRouterState state) => const _TermsPage();
}

class _TermsPage extends StatefulWidget {
  const _TermsPage();

  @override
  State<_TermsPage> createState() => _TermsPageState();
}

class _TermsPageState extends State<_TermsPage> {
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  Future<void> _show() async {
    if (!mounted || _showing) return;
    _showing = true;
    await showTelegramTermsSheet(
      context,
      isDismissible: false,
      enableDrag: false,
      onAccept: () async {
        await NavoRouter.prefs.setBool(NavoRouter.termsAcceptedKey, true);
      },
    );
    _showing = false;
    NavoRouter.refresh();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF0470F7), child: SizedBox.expand());
}

class _NavoRouteErrorView extends StatelessWidget {
  const _NavoRouteErrorView();

  @override
  Widget build(BuildContext context) {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.link_off_rounded,
                      size: 44,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      isChinese ? '无法打开此页面' : 'Unable to open this page',
                      style: Theme.of(context).textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    NavoGlassButton(
                      prominent: true,
                      onPressed: () => const MessagesRouteData().go(context),
                      child: Text(isChinese ? '返回消息' : 'Back to Messages'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

@TypedGoRoute<LoginRouteData>(
  path: '/login',
  routes: <TypedRoute<RouteData>>[
    TypedGoRoute<LoginAccountRestoreRouteData>(path: 'account-restore'),
    TypedGoRoute<LoginProxyRouteData>(path: 'proxy'),
    TypedGoRoute<LoginCountryRouteData>(path: 'country'),
    TypedGoRoute<LoginApiCredentialsRouteData>(path: 'api-credentials'),
    TypedGoRoute<LoginPageRouteData>(path: 'page/:entryId'),
  ],
)
class LoginRouteData extends GoRouteData with $LoginRouteData {
  const LoginRouteData();

  @override
  Widget build(BuildContext context, GoRouterState state) => const LoginView();
}

class LoginAccountRestoreRouteData extends GoRouteData
    with $LoginAccountRestoreRouteData {
  const LoginAccountRestoreRouteData();

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      const AccountBackupView(
        showCreateAction: false,
        closeAfterRestore: true,
        returnToPhoneOnBack: true,
        excludeLoggedInBackups: true,
      );
}

class LoginProxyRouteData extends GoRouteData with $LoginProxyRouteData {
  const LoginProxyRouteData({this.guideFromLogin = false});

  final bool guideFromLogin;

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      ProxyView(allowOfflineSave: true, guideFromLogin: guideFromLogin);
}

class LoginCountryRouteData extends GoRouteData with $LoginCountryRouteData {
  const LoginCountryRouteData();

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      const CountryPickerView();
}

class LoginApiCredentialsRouteData extends GoRouteData
    with $LoginApiCredentialsRouteData {
  const LoginApiCredentialsRouteData();

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      ApiCredentialsView(onSaved: context.read<AuthManager>().retryStart);
}

class LoginPageRouteData extends GoRouteData with $LoginPageRouteData {
  const LoginPageRouteData({required this.entryId});

  final String entryId;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final payload = NavoRouter.ephemeralEntry(context, entryId);
    return MaterialPage<void>(
      key: state.pageKey,
      fullscreenDialog: payload?.fullscreenDialog ?? false,
      child: payload?.child ?? const SizedBox.shrink(),
    );
  }
}

@TypedStatefulShellRoute<AppShellRouteData>(
  branches: <TypedStatefulShellBranch<StatefulShellBranchData>>[
    TypedStatefulShellBranch<MessagesBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<MessagesRouteData>(
          path: '/app/messages',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<ChatRouteData>(
              path: 'chat/:chatId',
              routes: <TypedRoute<RouteData>>[
                TypedGoRoute<ChatInfoRouteData>(path: 'profile'),
                TypedGoRoute<ChatUserProfileRouteData>(
                  path: 'profile/user/:userId',
                ),
                TypedGoRoute<ChatPageRouteData>(path: ':pageKind/:entryId'),
              ],
            ),
            TypedGoRoute<TransientPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<ChannelsBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<ChannelsRouteData>(
          path: '/app/channels',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<ChannelsPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<ContactsBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<ContactsRouteData>(
          path: '/app/contacts',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<UserProfileRouteData>(path: 'profile/:userId'),
            TypedGoRoute<ContactsPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<MomentsBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<MomentsRouteData>(
          path: '/app/moments',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<MomentsPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<ReadLaterBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<ReadLaterRouteData>(
          path: '/app/read-later',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<ReadLaterPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<WorkMemoryBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<WorkMemoryRouteData>(
          path: '/app/work-memory',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<WorkMemoryPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<SettingsBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<SettingsRouteData>(
          path: '/app/settings',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<SettingsPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<ArchivedBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<ArchivedRouteData>(
          path: '/app/archived',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<ArchivedPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<SavedBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<SavedRouteData>(
          path: '/app/saved',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<SavedPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
    TypedStatefulShellBranch<AiClientBranchData>(
      routes: <TypedRoute<RouteData>>[
        TypedGoRoute<AiClientRouteData>(
          path: '/app/ai',
          routes: <TypedRoute<RouteData>>[
            TypedGoRoute<AiClientPageRouteData>(path: 'page/:entryId'),
          ],
        ),
      ],
    ),
  ],
)
class AppShellRouteData extends StatefulShellRouteData {
  const AppShellRouteData();

  static Widget $navigatorContainerBuilder(
    BuildContext context,
    StatefulNavigationShell navigationShell,
    List<Widget> children,
  ) => ListenableBuilder(
    listenable: MemoryBudgetController.shared,
    builder: (context, _) => BoundedBranchNavigator(
      index: navigationShell.currentIndex,
      children: children,
      protectedBranches: {
        for (var i = 0; i < navigationShell.route.branches.length; i++)
          if (navigationShell.route.branches[i].navigatorKey.currentState
                  ?.canPop() ??
              false)
            i,
      },
      maxRetainedRoots: MemoryBudgetController.shared.compact
          ? 1
          : MemoryBudgetController.maxRetainedTabs,
    ),
  );

  @override
  Widget builder(
    BuildContext context,
    GoRouterState state,
    StatefulNavigationShell navigationShell,
  ) => MainTabView(navigationShell: navigationShell, routeState: state);
}

class MessagesBranchData extends StatefulShellBranchData {
  const MessagesBranchData();
  static final $observers = _branchObservers();
}

class ChannelsBranchData extends StatefulShellBranchData {
  const ChannelsBranchData();
  static final $observers = _branchObservers();
}

class ContactsBranchData extends StatefulShellBranchData {
  const ContactsBranchData();
  static final $observers = _branchObservers();
}

class MomentsBranchData extends StatefulShellBranchData {
  const MomentsBranchData();
  static final $observers = _branchObservers();
}

class ReadLaterBranchData extends StatefulShellBranchData {
  const ReadLaterBranchData();
  static final $observers = _branchObservers();
}

class WorkMemoryBranchData extends StatefulShellBranchData {
  const WorkMemoryBranchData();
  static final $observers = _branchObservers();
}

class SettingsBranchData extends StatefulShellBranchData {
  const SettingsBranchData();
  static final $observers = _branchObservers();
}

class ArchivedBranchData extends StatefulShellBranchData {
  const ArchivedBranchData();
  static final $observers = _branchObservers();
}

class SavedBranchData extends StatefulShellBranchData {
  const SavedBranchData();
  static final $observers = _branchObservers();
}

class AiClientBranchData extends StatefulShellBranchData {
  const AiClientBranchData();
  static final $observers = _branchObservers();
}

List<NavigatorObserver> _branchObservers() {
  final observers = <NavigatorObserver>[
    _VisibleNavigationObserver(),
    MotionNavigatorObserver(),
    AppReviewNavigatorObserver(),
  ];
  try {
    if (TelemetryConfig.analyticsEnabled && Firebase.apps.isNotEmpty) {
      observers.add(
        FirebaseAnalyticsObserver(analytics: FirebaseAnalytics.instance),
      );
    }
  } catch (_) {}
  return observers;
}

class _VisibleNavigationObserver extends NavigatorObserver {
  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    NavoRouter._recordVisibleRoute(topRoute.settings);
  }
}

abstract class _BranchRouteData extends GoRouteData {
  const _BranchRouteData(this.tabId);

  final String tabId;

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      RouterBranchRoot(tabId: tabId);
}

class MessagesRouteData extends _BranchRouteData with $MessagesRouteData {
  const MessagesRouteData() : super(BottomTabIds.messages);
}

class ChannelsRouteData extends _BranchRouteData with $ChannelsRouteData {
  const ChannelsRouteData() : super(BottomTabIds.channels);
}

class ContactsRouteData extends _BranchRouteData with $ContactsRouteData {
  const ContactsRouteData() : super(BottomTabIds.contacts);
}

class MomentsRouteData extends _BranchRouteData with $MomentsRouteData {
  const MomentsRouteData() : super(BottomTabIds.moments);
}

class ReadLaterRouteData extends _BranchRouteData with $ReadLaterRouteData {
  const ReadLaterRouteData() : super(BottomTabIds.readLater);
}

class WorkMemoryRouteData extends _BranchRouteData with $WorkMemoryRouteData {
  const WorkMemoryRouteData() : super(BottomTabIds.workMemory);
}

class SettingsRouteData extends _BranchRouteData with $SettingsRouteData {
  const SettingsRouteData() : super(BottomTabIds.settings);
}

class ArchivedRouteData extends _BranchRouteData with $ArchivedRouteData {
  const ArchivedRouteData() : super(BottomTabIds.archived);
}

class SavedRouteData extends _BranchRouteData with $SavedRouteData {
  const SavedRouteData() : super(BottomTabIds.saved);
}

class AiClientRouteData extends _BranchRouteData with $AiClientRouteData {
  const AiClientRouteData() : super(BottomTabIds.aiClient);
}

class ChatRouteData extends GoRouteData with $ChatRouteData {
  const ChatRouteData({
    required this.chatId,
    this.messageId,
    this.threadId,
    this.title,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
  });

  final int chatId;
  final int? messageId;
  final int? threadId;
  final String? title;
  final bool keepProvidedTitle;
  final bool directMessagesTopic;
  final bool? forumTopicsMode;
  final bool? topicRailVertical;
  @override
  Widget build(BuildContext context, GoRouterState state) {
    final target = NavoRouter.chatSeed(
      context,
      chatId: chatId,
      messageId: messageId,
      threadId: threadId,
    );
    return ChatView(
      key: ValueKey('chat-$chatId-${threadId ?? 0}-${messageId ?? 0}'),
      chatId: chatId,
      title: target?.title ?? title ?? '',
      initialMessageId: messageId,
      messageThreadId: threadId,
      initialChat: target?.chat,
      seedMessage: target?.seedMessage,
      keepProvidedTitle: target?.keepProvidedTitle ?? keepProvidedTitle,
      directMessagesTopic: target?.directMessagesTopic ?? directMessagesTopic,
      forumTopicsMode: target?.forumTopicsMode ?? forumTopicsMode,
      topicRailVertical: target?.topicRailVertical ?? topicRailVertical,
      showHeaderDivider: false,
    );
  }
}

class ChatPageRouteData extends GoRouteData with $ChatPageRouteData {
  const ChatPageRouteData({
    required this.chatId,
    this.messageId,
    this.threadId,
    this.title,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
    required this.pageKind,
    required this.entryId,
  });

  final int chatId;
  final int? messageId;
  final int? threadId;
  final String? title;
  final bool keepProvidedTitle;
  final bool directMessagesTopic;
  final bool? forumTopicsMode;
  final bool? topicRailVertical;
  final String pageKind;
  final String entryId;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final payload = NavoRouter.ephemeralEntry(context, entryId);
    return MaterialPage<void>(
      key: state.pageKey,
      name: state.uri.toString(),
      arguments: <String, String>{
        ...state.pathParameters,
        ...state.uri.queryParameters,
        'navo.navigation.category': _pageCategory(payload?.child),
      },
      fullscreenDialog: payload?.fullscreenDialog ?? false,
      child: payload?.child ?? const SizedBox.shrink(),
    );
  }
}

class ChatInfoRouteData extends GoRouteData with $ChatInfoRouteData {
  const ChatInfoRouteData({
    required this.chatId,
    this.messageId,
    this.threadId,
    this.title,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
  });

  final int chatId;
  final int? messageId;
  final int? threadId;
  final String? title;
  final bool keepProvidedTitle;
  final bool directMessagesTopic;
  final bool? forumTopicsMode;
  final bool? topicRailVertical;

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      ChatInfoView(chatId: chatId, title: title ?? '');
}

class ChatUserProfileRouteData extends GoRouteData
    with $ChatUserProfileRouteData {
  const ChatUserProfileRouteData({
    required this.chatId,
    this.messageId,
    this.threadId,
    this.title,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
    required this.userId,
    this.name,
    this.folderChatId,
  });

  final int chatId;
  final int? messageId;
  final int? threadId;
  final String? title;
  final bool keepProvidedTitle;
  final bool directMessagesTopic;
  final bool? forumTopicsMode;
  final bool? topicRailVertical;
  final int userId;
  final String? name;
  final int? folderChatId;

  @override
  Widget build(BuildContext context, GoRouterState state) => ProfileDetailView(
    userId: userId,
    name: name ?? '',
    folderChatId: folderChatId,
  );
}

class UserProfileRouteData extends GoRouteData with $UserProfileRouteData {
  const UserProfileRouteData({required this.userId, this.name});

  final int userId;
  final String? name;

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      ProfileDetailView(userId: userId, name: name ?? '');
}

class TransientPageRouteData extends GoRouteData with $TransientPageRouteData {
  const TransientPageRouteData({required this.entryId});

  final String entryId;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final payload = NavoRouter.ephemeralEntry(context, entryId);
    return MaterialPage<void>(
      key: state.pageKey,
      name: state.uri.toString(),
      arguments: <String, String>{
        ...state.pathParameters,
        ...state.uri.queryParameters,
        'navo.navigation.category': _pageCategory(payload?.child),
      },
      fullscreenDialog: payload?.fullscreenDialog ?? false,
      child: payload?.child ?? const SizedBox.shrink(),
    );
  }
}

abstract class _TransientBranchPageRouteData extends GoRouteData {
  const _TransientBranchPageRouteData();

  String get entryId;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final payload = NavoRouter.ephemeralEntry(context, entryId);
    return MaterialPage<void>(
      key: state.pageKey,
      name: state.uri.toString(),
      arguments: <String, String>{
        ...state.pathParameters,
        ...state.uri.queryParameters,
        'navo.navigation.category': _pageCategory(payload?.child),
      },
      fullscreenDialog: payload?.fullscreenDialog ?? false,
      child: payload?.child ?? const SizedBox.shrink(),
    );
  }
}

class ChannelsPageRouteData extends _TransientBranchPageRouteData
    with $ChannelsPageRouteData {
  const ChannelsPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class ContactsPageRouteData extends _TransientBranchPageRouteData
    with $ContactsPageRouteData {
  const ContactsPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class MomentsPageRouteData extends _TransientBranchPageRouteData
    with $MomentsPageRouteData {
  const MomentsPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class ReadLaterPageRouteData extends _TransientBranchPageRouteData
    with $ReadLaterPageRouteData {
  const ReadLaterPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class WorkMemoryPageRouteData extends _TransientBranchPageRouteData
    with $WorkMemoryPageRouteData {
  const WorkMemoryPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class SettingsPageRouteData extends _TransientBranchPageRouteData
    with $SettingsPageRouteData {
  const SettingsPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class ArchivedPageRouteData extends _TransientBranchPageRouteData
    with $ArchivedPageRouteData {
  const ArchivedPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class SavedPageRouteData extends _TransientBranchPageRouteData
    with $SavedPageRouteData {
  const SavedPageRouteData({required this.entryId});
  @override
  final String entryId;
}

class AiClientPageRouteData extends _TransientBranchPageRouteData
    with $AiClientPageRouteData {
  const AiClientPageRouteData({required this.entryId});
  @override
  final String entryId;
}

String _removeTrailingPathSegments(Uri uri, int count) {
  final remaining = uri.pathSegments.length - count;
  if (remaining <= 0) return '/';
  final parentPath = '/${uri.pathSegments.take(remaining).join('/')}';
  return Uri(
    path: parentPath,
    queryParameters: uri.queryParameters.isEmpty ? null : uri.queryParameters,
  ).toString();
}

/// The content mounted at a branch root. On wide layouts the persistent list
/// is owned by [MainTabView], so the branch navigator only supplies details.
class RouterBranchRoot extends StatelessWidget {
  const RouterBranchRoot({super.key, required this.tabId});

  final String tabId;

  @override
  Widget build(BuildContext context) {
    if (usesSplitLayout(context)) {
      if (tabId == BottomTabIds.aiClient) return buildPhoneContent(context);
      if (tabId == BottomTabIds.saved) {
        return const SavedMessagesTabRoot();
      }
      return const SizedBox.expand();
    }
    return buildPhoneContent(context);
  }

  /// Builds the routed phone destination independently of host OS detection.
  /// The shell owns commands; the list owns their execution and scroll state.
  Widget buildPhoneContent(BuildContext context) {
    if (tabId == BottomTabIds.messages) {
      return ChatListView(
        controller: context.read<ChatListController>(),
        onChatSelected: (selection) => NavoRouter.openChat(
          context,
          NavoChatTarget(
            chatId: selection.chatId,
            title: selection.title,
            messageId: selection.initialMessageId,
            threadId: selection.messageThreadId,
            chat: selection.chat,
            seedMessage: selection.seedMessage,
            keepProvidedTitle: selection.keepProvidedTitle,
            directMessagesTopic: selection.directMessagesTopic,
            forumTopicsMode: selection.forumTopicsMode,
            topicRailVertical: selection.topicRailVertical,
          ),
        ),
      );
    }
    final destination = BottomTabCatalog.resolve(tabId);
    return destination?.rootBuilder(
          // A non-null callback means "render in the persistent split detail"
          // to every branch root. Mobile navigation is a push, so allowing the
          // callback here makes those pages hide their own back controls.
          onOpenDetail: null,
          onBackToMessages: () => const MessagesRouteData().go(context),
        ) ??
        const SizedBox.expand();
  }
}
