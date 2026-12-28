// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'navo_router.dart';

// **************************************************************************
// GoRouterGenerator
// **************************************************************************

List<RouteBase> get $appRoutes => [
  $splashRouteData,
  $onboardingRouteData,
  $termsRouteData,
  $loginRouteData,
  $appShellRouteData,
];

RouteBase get $splashRouteData => GoRouteData.$route(
  path: '/splash',
  hasOverriddenOnExit: false,
  factory: $SplashRouteData._fromState,
);

mixin $SplashRouteData on GoRouteData {
  static SplashRouteData _fromState(GoRouterState state) =>
      const SplashRouteData();

  @override
  String get location => GoRouteData.$location('/splash');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

RouteBase get $onboardingRouteData => GoRouteData.$route(
  path: '/onboarding',
  hasOverriddenOnExit: false,
  factory: $OnboardingRouteData._fromState,
);

mixin $OnboardingRouteData on GoRouteData {
  static OnboardingRouteData _fromState(GoRouterState state) =>
      const OnboardingRouteData();

  @override
  String get location => GoRouteData.$location('/onboarding');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

RouteBase get $termsRouteData => GoRouteData.$route(
  path: '/terms',
  hasOverriddenOnExit: false,
  factory: $TermsRouteData._fromState,
);

mixin $TermsRouteData on GoRouteData {
  static TermsRouteData _fromState(GoRouterState state) =>
      const TermsRouteData();

  @override
  String get location => GoRouteData.$location('/terms');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

RouteBase get $loginRouteData => GoRouteData.$route(
  path: '/login',
  hasOverriddenOnExit: false,
  factory: $LoginRouteData._fromState,
  routes: [
    GoRouteData.$route(
      path: 'account-restore',
      hasOverriddenOnExit: false,
      factory: $LoginAccountRestoreRouteData._fromState,
    ),
    GoRouteData.$route(
      path: 'proxy',
      hasOverriddenOnExit: false,
      factory: $LoginProxyRouteData._fromState,
    ),
    GoRouteData.$route(
      path: 'country',
      hasOverriddenOnExit: false,
      factory: $LoginCountryRouteData._fromState,
    ),
    GoRouteData.$route(
      path: 'api-credentials',
      hasOverriddenOnExit: false,
      factory: $LoginApiCredentialsRouteData._fromState,
    ),
    GoRouteData.$route(
      path: 'page/:entryId',
      hasOverriddenOnExit: false,
      factory: $LoginPageRouteData._fromState,
    ),
  ],
);

mixin $LoginRouteData on GoRouteData {
  static LoginRouteData _fromState(GoRouterState state) =>
      const LoginRouteData();

  @override
  String get location => GoRouteData.$location('/login');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $LoginAccountRestoreRouteData on GoRouteData {
  static LoginAccountRestoreRouteData _fromState(GoRouterState state) =>
      const LoginAccountRestoreRouteData();

  @override
  String get location => GoRouteData.$location('/login/account-restore');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $LoginProxyRouteData on GoRouteData {
  static LoginProxyRouteData _fromState(GoRouterState state) =>
      LoginProxyRouteData(
        guideFromLogin:
            _$convertMapValue(
              'guide-from-login',
              state.uri.queryParameters,
              _$boolConverter,
            ) ??
            false,
      );

  LoginProxyRouteData get _self => this as LoginProxyRouteData;

  @override
  String get location => GoRouteData.$location(
    '/login/proxy',
    queryParams: {
      if (_self.guideFromLogin != false)
        'guide-from-login': _self.guideFromLogin.toString(),
    },
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $LoginCountryRouteData on GoRouteData {
  static LoginCountryRouteData _fromState(GoRouterState state) =>
      const LoginCountryRouteData();

  @override
  String get location => GoRouteData.$location('/login/country');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $LoginApiCredentialsRouteData on GoRouteData {
  static LoginApiCredentialsRouteData _fromState(GoRouterState state) =>
      const LoginApiCredentialsRouteData();

  @override
  String get location => GoRouteData.$location('/login/api-credentials');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $LoginPageRouteData on GoRouteData {
  static LoginPageRouteData _fromState(GoRouterState state) =>
      LoginPageRouteData(entryId: state.pathParameters['entryId']!);

  LoginPageRouteData get _self => this as LoginPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/login/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

T? _$convertMapValue<T>(
  String key,
  Map<String, String> map,
  T? Function(String) converter,
) {
  final value = map[key];
  return value == null ? null : converter(value);
}

bool _$boolConverter(String value) {
  switch (value) {
    case 'true':
      return true;
    case 'false':
      return false;
    default:
      throw UnsupportedError('Cannot convert "$value" into a bool.');
  }
}

RouteBase get $appShellRouteData => StatefulShellRouteData.$route(
  navigatorContainerBuilder: AppShellRouteData.$navigatorContainerBuilder,
  factory: $AppShellRouteDataExtension._fromState,
  branches: [
    StatefulShellBranchData.$branch(
      observers: MessagesBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/messages',
          hasOverriddenOnExit: false,
          factory: $MessagesRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'chat/:chatId',
              hasOverriddenOnExit: false,
              factory: $ChatRouteData._fromState,
              routes: [
                GoRouteData.$route(
                  path: 'profile',
                  hasOverriddenOnExit: false,
                  factory: $ChatInfoRouteData._fromState,
                ),
                GoRouteData.$route(
                  path: 'profile/user/:userId',
                  hasOverriddenOnExit: false,
                  factory: $ChatUserProfileRouteData._fromState,
                ),
                GoRouteData.$route(
                  path: ':pageKind/:entryId',
                  hasOverriddenOnExit: false,
                  factory: $ChatPageRouteData._fromState,
                ),
              ],
            ),
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $TransientPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: ChannelsBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/channels',
          hasOverriddenOnExit: false,
          factory: $ChannelsRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $ChannelsPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: ContactsBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/contacts',
          hasOverriddenOnExit: false,
          factory: $ContactsRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'profile/:userId',
              hasOverriddenOnExit: false,
              factory: $UserProfileRouteData._fromState,
            ),
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $ContactsPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: MomentsBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/moments',
          hasOverriddenOnExit: false,
          factory: $MomentsRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $MomentsPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: ReadLaterBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/read-later',
          hasOverriddenOnExit: false,
          factory: $ReadLaterRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $ReadLaterPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: WorkMemoryBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/work-memory',
          hasOverriddenOnExit: false,
          factory: $WorkMemoryRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $WorkMemoryPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: SettingsBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/settings',
          hasOverriddenOnExit: false,
          factory: $SettingsRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $SettingsPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: ArchivedBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/archived',
          hasOverriddenOnExit: false,
          factory: $ArchivedRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $ArchivedPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: SavedBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/saved',
          hasOverriddenOnExit: false,
          factory: $SavedRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $SavedPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranchData.$branch(
      observers: AiClientBranchData.$observers,
      routes: [
        GoRouteData.$route(
          path: '/app/ai',
          hasOverriddenOnExit: false,
          factory: $AiClientRouteData._fromState,
          routes: [
            GoRouteData.$route(
              path: 'page/:entryId',
              hasOverriddenOnExit: false,
              factory: $AiClientPageRouteData._fromState,
            ),
          ],
        ),
      ],
    ),
  ],
);

extension $AppShellRouteDataExtension on AppShellRouteData {
  static AppShellRouteData _fromState(GoRouterState state) =>
      const AppShellRouteData();
}

mixin $MessagesRouteData on GoRouteData {
  static MessagesRouteData _fromState(GoRouterState state) =>
      const MessagesRouteData();

  @override
  String get location => GoRouteData.$location('/app/messages');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ChatRouteData on GoRouteData {
  static ChatRouteData _fromState(GoRouterState state) => ChatRouteData(
    chatId: int.parse(state.pathParameters['chatId']!),
    messageId: _$convertMapValue(
      'message-id',
      state.uri.queryParameters,
      int.tryParse,
    ),
    threadId: _$convertMapValue(
      'thread-id',
      state.uri.queryParameters,
      int.tryParse,
    ),
    title: state.uri.queryParameters['title'],
    keepProvidedTitle:
        _$convertMapValue(
          'keep-provided-title',
          state.uri.queryParameters,
          _$boolConverter,
        ) ??
        false,
    directMessagesTopic:
        _$convertMapValue(
          'direct-messages-topic',
          state.uri.queryParameters,
          _$boolConverter,
        ) ??
        false,
    forumTopicsMode: _$convertMapValue(
      'forum-topics-mode',
      state.uri.queryParameters,
      _$boolConverter,
    ),
    topicRailVertical: _$convertMapValue(
      'topic-rail-vertical',
      state.uri.queryParameters,
      _$boolConverter,
    ),
  );

  ChatRouteData get _self => this as ChatRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/messages/chat/${Uri.encodeComponent(_self.chatId.toString())}',
    queryParams: {
      if (_self.messageId != null) 'message-id': _self.messageId!.toString(),
      if (_self.threadId != null) 'thread-id': _self.threadId!.toString(),
      if (_self.title != null) 'title': _self.title,
      if (_self.keepProvidedTitle != false)
        'keep-provided-title': _self.keepProvidedTitle.toString(),
      if (_self.directMessagesTopic != false)
        'direct-messages-topic': _self.directMessagesTopic.toString(),
      if (_self.forumTopicsMode != null)
        'forum-topics-mode': _self.forumTopicsMode!.toString(),
      if (_self.topicRailVertical != null)
        'topic-rail-vertical': _self.topicRailVertical!.toString(),
    },
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ChatInfoRouteData on GoRouteData {
  static ChatInfoRouteData _fromState(GoRouterState state) => ChatInfoRouteData(
    chatId: int.parse(state.pathParameters['chatId']!),
    messageId: _$convertMapValue(
      'message-id',
      state.uri.queryParameters,
      int.tryParse,
    ),
    threadId: _$convertMapValue(
      'thread-id',
      state.uri.queryParameters,
      int.tryParse,
    ),
    title: state.uri.queryParameters['title'],
    keepProvidedTitle:
        _$convertMapValue(
          'keep-provided-title',
          state.uri.queryParameters,
          _$boolConverter,
        ) ??
        false,
    directMessagesTopic:
        _$convertMapValue(
          'direct-messages-topic',
          state.uri.queryParameters,
          _$boolConverter,
        ) ??
        false,
    forumTopicsMode: _$convertMapValue(
      'forum-topics-mode',
      state.uri.queryParameters,
      _$boolConverter,
    ),
    topicRailVertical: _$convertMapValue(
      'topic-rail-vertical',
      state.uri.queryParameters,
      _$boolConverter,
    ),
  );

  ChatInfoRouteData get _self => this as ChatInfoRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/messages/chat/${Uri.encodeComponent(_self.chatId.toString())}/profile',
    queryParams: {
      if (_self.messageId != null) 'message-id': _self.messageId!.toString(),
      if (_self.threadId != null) 'thread-id': _self.threadId!.toString(),
      if (_self.title != null) 'title': _self.title,
      if (_self.keepProvidedTitle != false)
        'keep-provided-title': _self.keepProvidedTitle.toString(),
      if (_self.directMessagesTopic != false)
        'direct-messages-topic': _self.directMessagesTopic.toString(),
      if (_self.forumTopicsMode != null)
        'forum-topics-mode': _self.forumTopicsMode!.toString(),
      if (_self.topicRailVertical != null)
        'topic-rail-vertical': _self.topicRailVertical!.toString(),
    },
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ChatUserProfileRouteData on GoRouteData {
  static ChatUserProfileRouteData _fromState(GoRouterState state) =>
      ChatUserProfileRouteData(
        chatId: int.parse(state.pathParameters['chatId']!),
        userId: int.parse(state.pathParameters['userId']!),
        messageId: _$convertMapValue(
          'message-id',
          state.uri.queryParameters,
          int.tryParse,
        ),
        threadId: _$convertMapValue(
          'thread-id',
          state.uri.queryParameters,
          int.tryParse,
        ),
        title: state.uri.queryParameters['title'],
        keepProvidedTitle:
            _$convertMapValue(
              'keep-provided-title',
              state.uri.queryParameters,
              _$boolConverter,
            ) ??
            false,
        directMessagesTopic:
            _$convertMapValue(
              'direct-messages-topic',
              state.uri.queryParameters,
              _$boolConverter,
            ) ??
            false,
        forumTopicsMode: _$convertMapValue(
          'forum-topics-mode',
          state.uri.queryParameters,
          _$boolConverter,
        ),
        topicRailVertical: _$convertMapValue(
          'topic-rail-vertical',
          state.uri.queryParameters,
          _$boolConverter,
        ),
        name: state.uri.queryParameters['name'],
        folderChatId: _$convertMapValue(
          'folder-chat-id',
          state.uri.queryParameters,
          int.tryParse,
        ),
      );

  ChatUserProfileRouteData get _self => this as ChatUserProfileRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/messages/chat/${Uri.encodeComponent(_self.chatId.toString())}/profile/user/${Uri.encodeComponent(_self.userId.toString())}',
    queryParams: {
      if (_self.messageId != null) 'message-id': _self.messageId!.toString(),
      if (_self.threadId != null) 'thread-id': _self.threadId!.toString(),
      if (_self.title != null) 'title': _self.title,
      if (_self.keepProvidedTitle != false)
        'keep-provided-title': _self.keepProvidedTitle.toString(),
      if (_self.directMessagesTopic != false)
        'direct-messages-topic': _self.directMessagesTopic.toString(),
      if (_self.forumTopicsMode != null)
        'forum-topics-mode': _self.forumTopicsMode!.toString(),
      if (_self.topicRailVertical != null)
        'topic-rail-vertical': _self.topicRailVertical!.toString(),
      if (_self.name != null) 'name': _self.name,
      if (_self.folderChatId != null)
        'folder-chat-id': _self.folderChatId!.toString(),
    },
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ChatPageRouteData on GoRouteData {
  static ChatPageRouteData _fromState(GoRouterState state) => ChatPageRouteData(
    chatId: int.parse(state.pathParameters['chatId']!),
    pageKind: state.pathParameters['pageKind']!,
    entryId: state.pathParameters['entryId']!,
    messageId: _$convertMapValue(
      'message-id',
      state.uri.queryParameters,
      int.tryParse,
    ),
    threadId: _$convertMapValue(
      'thread-id',
      state.uri.queryParameters,
      int.tryParse,
    ),
    title: state.uri.queryParameters['title'],
    keepProvidedTitle:
        _$convertMapValue(
          'keep-provided-title',
          state.uri.queryParameters,
          _$boolConverter,
        ) ??
        false,
    directMessagesTopic:
        _$convertMapValue(
          'direct-messages-topic',
          state.uri.queryParameters,
          _$boolConverter,
        ) ??
        false,
    forumTopicsMode: _$convertMapValue(
      'forum-topics-mode',
      state.uri.queryParameters,
      _$boolConverter,
    ),
    topicRailVertical: _$convertMapValue(
      'topic-rail-vertical',
      state.uri.queryParameters,
      _$boolConverter,
    ),
  );

  ChatPageRouteData get _self => this as ChatPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/messages/chat/${Uri.encodeComponent(_self.chatId.toString())}/${Uri.encodeComponent(_self.pageKind)}/${Uri.encodeComponent(_self.entryId)}',
    queryParams: {
      if (_self.messageId != null) 'message-id': _self.messageId!.toString(),
      if (_self.threadId != null) 'thread-id': _self.threadId!.toString(),
      if (_self.title != null) 'title': _self.title,
      if (_self.keepProvidedTitle != false)
        'keep-provided-title': _self.keepProvidedTitle.toString(),
      if (_self.directMessagesTopic != false)
        'direct-messages-topic': _self.directMessagesTopic.toString(),
      if (_self.forumTopicsMode != null)
        'forum-topics-mode': _self.forumTopicsMode!.toString(),
      if (_self.topicRailVertical != null)
        'topic-rail-vertical': _self.topicRailVertical!.toString(),
    },
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $TransientPageRouteData on GoRouteData {
  static TransientPageRouteData _fromState(GoRouterState state) =>
      TransientPageRouteData(entryId: state.pathParameters['entryId']!);

  TransientPageRouteData get _self => this as TransientPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/messages/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ChannelsRouteData on GoRouteData {
  static ChannelsRouteData _fromState(GoRouterState state) =>
      const ChannelsRouteData();

  @override
  String get location => GoRouteData.$location('/app/channels');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ChannelsPageRouteData on GoRouteData {
  static ChannelsPageRouteData _fromState(GoRouterState state) =>
      ChannelsPageRouteData(entryId: state.pathParameters['entryId']!);

  ChannelsPageRouteData get _self => this as ChannelsPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/channels/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ContactsRouteData on GoRouteData {
  static ContactsRouteData _fromState(GoRouterState state) =>
      const ContactsRouteData();

  @override
  String get location => GoRouteData.$location('/app/contacts');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $UserProfileRouteData on GoRouteData {
  static UserProfileRouteData _fromState(GoRouterState state) =>
      UserProfileRouteData(
        userId: int.parse(state.pathParameters['userId']!),
        name: state.uri.queryParameters['name'],
      );

  UserProfileRouteData get _self => this as UserProfileRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/contacts/profile/${Uri.encodeComponent(_self.userId.toString())}',
    queryParams: {if (_self.name != null) 'name': _self.name},
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ContactsPageRouteData on GoRouteData {
  static ContactsPageRouteData _fromState(GoRouterState state) =>
      ContactsPageRouteData(entryId: state.pathParameters['entryId']!);

  ContactsPageRouteData get _self => this as ContactsPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/contacts/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $MomentsRouteData on GoRouteData {
  static MomentsRouteData _fromState(GoRouterState state) =>
      const MomentsRouteData();

  @override
  String get location => GoRouteData.$location('/app/moments');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $MomentsPageRouteData on GoRouteData {
  static MomentsPageRouteData _fromState(GoRouterState state) =>
      MomentsPageRouteData(entryId: state.pathParameters['entryId']!);

  MomentsPageRouteData get _self => this as MomentsPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/moments/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ReadLaterRouteData on GoRouteData {
  static ReadLaterRouteData _fromState(GoRouterState state) =>
      const ReadLaterRouteData();

  @override
  String get location => GoRouteData.$location('/app/read-later');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ReadLaterPageRouteData on GoRouteData {
  static ReadLaterPageRouteData _fromState(GoRouterState state) =>
      ReadLaterPageRouteData(entryId: state.pathParameters['entryId']!);

  ReadLaterPageRouteData get _self => this as ReadLaterPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/read-later/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $WorkMemoryRouteData on GoRouteData {
  static WorkMemoryRouteData _fromState(GoRouterState state) =>
      const WorkMemoryRouteData();

  @override
  String get location => GoRouteData.$location('/app/work-memory');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $WorkMemoryPageRouteData on GoRouteData {
  static WorkMemoryPageRouteData _fromState(GoRouterState state) =>
      WorkMemoryPageRouteData(entryId: state.pathParameters['entryId']!);

  WorkMemoryPageRouteData get _self => this as WorkMemoryPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/work-memory/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $SettingsRouteData on GoRouteData {
  static SettingsRouteData _fromState(GoRouterState state) =>
      const SettingsRouteData();

  @override
  String get location => GoRouteData.$location('/app/settings');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $SettingsPageRouteData on GoRouteData {
  static SettingsPageRouteData _fromState(GoRouterState state) =>
      SettingsPageRouteData(entryId: state.pathParameters['entryId']!);

  SettingsPageRouteData get _self => this as SettingsPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/settings/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ArchivedRouteData on GoRouteData {
  static ArchivedRouteData _fromState(GoRouterState state) =>
      const ArchivedRouteData();

  @override
  String get location => GoRouteData.$location('/app/archived');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $ArchivedPageRouteData on GoRouteData {
  static ArchivedPageRouteData _fromState(GoRouterState state) =>
      ArchivedPageRouteData(entryId: state.pathParameters['entryId']!);

  ArchivedPageRouteData get _self => this as ArchivedPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/archived/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $SavedRouteData on GoRouteData {
  static SavedRouteData _fromState(GoRouterState state) =>
      const SavedRouteData();

  @override
  String get location => GoRouteData.$location('/app/saved');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $SavedPageRouteData on GoRouteData {
  static SavedPageRouteData _fromState(GoRouterState state) =>
      SavedPageRouteData(entryId: state.pathParameters['entryId']!);

  SavedPageRouteData get _self => this as SavedPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/saved/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $AiClientRouteData on GoRouteData {
  static AiClientRouteData _fromState(GoRouterState state) =>
      const AiClientRouteData();

  @override
  String get location => GoRouteData.$location('/app/ai');

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}

mixin $AiClientPageRouteData on GoRouteData {
  static AiClientPageRouteData _fromState(GoRouterState state) =>
      AiClientPageRouteData(entryId: state.pathParameters['entryId']!);

  AiClientPageRouteData get _self => this as AiClientPageRouteData;

  @override
  String get location => GoRouteData.$location(
    '/app/ai/page/${Uri.encodeComponent(_self.entryId)}',
  );

  @override
  void go(BuildContext context) => context.go(location);

  @override
  Future<T?> push<T>(BuildContext context) => context.push<T>(location);

  @override
  void pushReplacement(BuildContext context) =>
      context.pushReplacement(location);

  @override
  void replace(BuildContext context) => context.replace(location);
}
