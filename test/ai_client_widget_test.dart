import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/chat_input_data.dart';
import 'package:Kelivo/core/models/conversation.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart'
    show ProviderConfig, SettingsProvider;
import 'package:Kelivo/core/services/auth/provider_oauth_service.dart';
import 'package:Kelivo/features/home/controllers/home_page_controller.dart';
import 'package:Kelivo/features/home/pages/home_page.dart' show HomePage;
import 'package:Kelivo/features/model/widgets/model_select_sheet.dart'
    show activeModelController;
import 'package:Kelivo/features/provider/widgets/oauth_login_panel.dart';
import 'package:Kelivo/features/provider/widgets/subscription_model_check.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/main.dart' show KelivoPane;
import 'package:Kelivo/navo/access.dart';
import 'package:Kelivo/navo/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/client/client_store.dart';
import 'package:navo/ai/client/connect_model.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LocalTitleHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..findProxy = (uri) {
        if (uri.host != '127.0.0.1') throw StateError('nonlocal');
        return 'DIRECT';
      };
  }
}

class _Assistants extends Fake
    with ChangeNotifier
    implements AssistantProvider {
  Assistant selected = const Assistant(
    id: 'sample',
    name: 'Sample assistant',
    chatModelProvider: 'other',
    chatModelId: 'assistant-model',
  );
  @override
  Assistant resolveConversationAssistant(String? assistantId) => selected;
  @override
  Future<void> updateAssistant(Assistant updated) async {
    selected = updated;
    notifyListeners();
  }
}

class _Chat extends Fake with ChangeNotifier implements HomePageController {
  @override
  final Conversation currentConversation = Conversation(
    title: 'Pinned',
    chatModelProvider: 'other',
    chatModelId: 'old-model',
  );
  @override
  bool get isCurrentConversationLoading => false;
  @override
  Future<void> setConversationModel({
    String? providerKey,
    String? modelId,
  }) async {
    currentConversation.chatModelProvider = providerKey;
    currentConversation.chatModelId = modelId;
    notifyListeners();
  }
}

class _AvatarSettings extends Fake
    with ChangeNotifier
    implements SettingsProvider {
  @override
  final providerConfigs = <String, ProviderConfig>{};
  @override
  String? currentModelId;
  @override
  bool perChatModelEnabled = true;
  @override
  String? currentModelProvider;
  @override
  Future<void> setCurrentModel(String providerKey, String modelId) async {
    currentModelProvider = providerKey;
    currentModelId = modelId;
    notifyListeners();
  }

  @override
  ProviderConfig getProviderConfig(String id, {String? defaultName}) =>
      providerConfigs[id] ??
      ProviderConfig(
        id: id,
        name: defaultName ?? id,
        enabled: true,
        apiKey: '',
        baseUrl: '',
      );
}

class _LoginProbe extends ProviderOAuthService {
  final attempts = <(OAuthProvider, bool)>[];
  @override
  Future<ProviderConfig> login({
    required OAuthProvider provider,
    required OAuthCancellation cancellation,
    required void Function(OAuthLoginPrompt) onPrompt,
    String? providerId,
    bool deviceCode = true,
    Future<bool> Function(Uri)? launcher,
  }) async {
    attempts.add((provider, deviceCode));
    onPrompt(
      OAuthLoginPrompt(
        url: Uri.https('example.invalid', '/authorize'),
        browserAuthorization: !deviceCode,
        userCode: deviceCode ? 'TEST-ONLY' : null,
        submitAuthorizationCode: deviceCode ? null : (input) => false,
      ),
    );
    await cancellation.whenCancelled;
    cancellation.check();
    throw StateError('missing cancellation');
  }
}

class _SignedIn extends ProviderOAuthService {
  _SignedIn(this.settings);
  final _AvatarSettings settings;
  int syncs = 0;
  int refreshes = 0;
  @override
  Future<ProviderConfig> login({
    required OAuthProvider provider,
    required OAuthCancellation cancellation,
    required void Function(OAuthLoginPrompt) onPrompt,
    String? providerId,
    bool deviceCode = true,
    Future<bool> Function(Uri)? launcher,
  }) async {
    final c = ProviderConfig(
      id: 'oauth_${provider.name}_sample',
      name: provider.displayName,
      apiKey: '',
      baseUrl: provider.baseUrl,
      enabled: true,
      oauthProvider: provider,
      oauthCredentials: ProviderOAuthCredentials(
        accessToken: 'sample',
        refreshToken: 'sample2',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        sessionId: 'fixture',
      ),
    );
    return settings.providerConfigs[c.id] = c;
  }

  @override
  Future<void> syncModels(
    String id, {
    bool checkLatestCodexVersion = false,
  }) async {
    if (++syncs == 1) {
      throw const ProviderOAuthException(
        ProviderOAuthFailure.requestRejected,
        statusCode: 503,
      );
    }
    final config = settings.providerConfigs[id]!;
    settings.providerConfigs[id] = config.copyWith(
      models: [
        config.oauthProvider == OAuthProvider.claude
            ? 'claude-sonnet-4-6'
            : 'kimi-for-coding',
        'hidden',
      ],
      disabledModels: {'hidden'},
    );
  }

  @override
  Future<ProviderUsageSnapshot> fetchUsage(ProviderConfig config) async {
    refreshes++;
    return cachedUsage(config);
  }

  @override
  ProviderUsageSnapshot cachedUsage(ProviderConfig config) =>
      ProviderUsageSnapshot(
        windows: const [
          ProviderUsageWindow(
            id: 'primary',
            duration: Duration(hours: 5),
            usedPercent: 18,
          ),
          ProviderUsageWindow(
            id: 'weekly',
            duration: Duration(days: 7),
            usedPercent: 32,
          ),
        ],
        fetchedAt: DateTime.now(),
      );
}

void main() {
  for (final provider in [OAuthProvider.kimi, OAuthProvider.claude]) {
    testWidgets(
      '${provider.name} can recover failed discovery and pick a default on a small phone',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 720);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final settings = _AvatarSettings();
        final chat = _Chat();
        activeModelController[settings] = chat;
        addTearDown(chat.dispose);
        final service = _SignedIn(settings);
        addTearDown(service.dispose);
        const output = String.fromEnvironment('NAVO_UI_PREVIEW_DIR');
        if (output.isNotEmpty && Platform.isMacOS) {
          await tester.runAsync(() async {
            for (final (family, file) in [
              ('Preview', 'SFNS.ttf'),
              ('Han', 'STHeiti Light.ttc'),
            ]) {
              final loader = FontLoader(family);
              loader.addFont(
                File(
                  '/System/Library/Fonts/$file',
                ).readAsBytes().then(ByteData.sublistView),
              );
              await loader.load();
            }
            final manifest =
                jsonDecode(await rootBundle.loadString('FontManifest.json'))
                    as List;
            for (final entry in manifest) {
              final loader = FontLoader(entry['family'] as String);
              for (final asset in entry['fonts'] as List) {
                loader.addFont(rootBundle.load(asset['asset'] as String));
              }
              await loader.load();
            }
          });
        }
        final palette = AppColors.light;
        final key = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: navoComponentTheme(
              ThemeData(
                colorScheme: navoColorScheme(palette, Brightness.light),
                extensions: [palette],
                scaffoldBackgroundColor: palette.background,
                fontFamily: 'Preview',
                fontFamilyFallback: const ['Han'],
              ),
            ),
            locale: const Locale('zh', 'CN'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RepaintBoundary(
              key: key,
              child: Scaffold(
                body: ListenableProvider<SettingsProvider>.value(
                  value: settings,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: OAuthLoginPanel(
                      service: service,
                      onViewDetails: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('account-${provider.name}')));
        await tester.pumpAndSettle();
        expect(find.textContaining('503'), findsOneWidget);
        expect(find.byKey(const ValueKey('subscription-test')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('subscription-resync')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('subscription-test')), findsOneWidget);
        expect(find.text('hidden'), findsNothing);
        expect(find.byKey(const ValueKey('subscription-result')), findsNothing);
        expect(service.refreshes, 1);
        final choose = find.byKey(const ValueKey('subscription-default'));
        await tester.ensureVisible(choose);
        await tester.tap(choose);
        await tester.pumpAndSettle();
        expect(
          settings.currentModelId,
          provider == OAuthProvider.kimi
              ? 'kimi-for-coding'
              : 'claude-sonnet-4-6',
        );
        expect(
          settings.currentModelProvider,
          settings.providerConfigs.keys.single,
        );
        if (output.isNotEmpty) {
          final boundary =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 1.5);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            await Directory(output).create(recursive: true);
            await File(
              '$output/ai-${provider.name}-signed.png',
            ).writeAsBytes(data!.buffer.asUint8List());
            image.dispose();
          });
        }
        final target = find.byKey(const ValueKey('subscription-switch'));
        expect(find.textContaining('old-model'), findsOneWidget);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(chat.currentConversation.chatModelId, settings.currentModelId);
        expect(
          chat.currentConversation.chatModelProvider,
          settings.currentModelProvider,
        );
        expect(
          find.byKey(const ValueKey('subscription-current')),
          findsOneWidget,
        );
        expect(target, findsNothing);
        expect(find.textContaining('old-model'), findsNothing);
      },
    );
  }

  testWidgets(
    'Default mode switches the named assistant and preserves the global model and inactive chat pin',
    (tester) async {
      final settings = _AvatarSettings()
        ..perChatModelEnabled = false
        ..currentModelId = 'global'
        ..currentModelProvider = 'other';
      final service = _SignedIn(settings);
      final chat = _Chat();
      final assistants = _Assistants();
      activeModelController[settings] = chat;
      addTearDown(chat.dispose);
      addTearDown(assistants.dispose);
      addTearDown(service.dispose);
      final config = (await service.login(
        provider: OAuthProvider.kimi,
        cancellation: OAuthCancellation(),
        onPrompt: (_) {},
      )).copyWith(models: ['kimi-for-coding']);
      settings.providerConfigs[config.id] = config;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: MultiProvider(
              providers: [
                ListenableProvider<SettingsProvider>.value(value: settings),
                ListenableProvider<AssistantProvider>.value(value: assistants),
              ],
              child: SubscriptionModelCheck(
                config: config,
                refreshUsage: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('subscription-switch'));
      expect(find.textContaining('Sample assistant'), findsOneWidget);
      expect(find.textContaining('assistant-model'), findsOneWidget);
      settings.providerConfigs.remove(config.id);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(assistants.selected.chatModelId, 'assistant-model');
      settings.providerConfigs[config.id] = config;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(assistants.selected.chatModelProvider, config.id);
      expect(assistants.selected.chatModelId, 'kimi-for-coding');
      expect(chat.currentConversation.chatModelId, 'old-model');
      expect(settings.currentModelId, 'global');
      expect(button, findsNothing);
    },
  );

  testWidgets('Trial requests start only on tap and ignore cancelled replies', (
    tester,
  ) async {
    final settings = _AvatarSettings();
    final service = _SignedIn(settings);
    addTearDown(service.dispose);
    final config = (await service.login(
      provider: OAuthProvider.kimi,
      cancellation: OAuthCancellation(),
      onPrompt: (_) {},
    )).copyWith(models: ['kimi-for-coding']);
    final calls = <Completer<void>>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListenableProvider<SettingsProvider>.value(
            value: settings,
            child: SubscriptionModelCheck(
              config: config,
              refreshUsage: () async {
                await service.fetchUsage(config);
              },
              probe: (c, m, id) {
                calls.add(Completer<void>());
                return calls.last.future;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    final button = find.byKey(const ValueKey('subscription-test'));
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    calls.first.complete();
    await tester.pumpAndSettle();
    expect(service.refreshes, 0);
    expect(find.byKey(const ValueKey('subscription-result')), findsNothing);
    await tester.tap(button);
    calls.last.completeError(
      const ProviderOAuthException(
        ProviderOAuthFailure.requestRejected,
        statusCode: 403,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('403'), findsOneWidget);
    await tester.tap(button);
    calls.last.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('403'), findsNothing);
    expect(calls, hasLength(3));
    expect(service.refreshes, 1);
  });

  testWidgets(
    'Subscription buttons start the right grant and cancel without retaining codes',
    (tester) async {
      final service = _LoginProbe();
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableProvider<SettingsProvider>.value(
                value: _AvatarSettings(),
                child: OAuthLoginPanel(service: service),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final provider in [
        OAuthProvider.kimi,
        OAuthProvider.claude,
        OAuthProvider.claude,
      ]) {
        final button = find.byKey(ValueKey('account-${provider.name}'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(service.attempts.last, (
          provider,
          provider == OAuthProvider.kimi,
        ));
        expect(
          find.byKey(const ValueKey('personal-account-key')),
          findsNothing,
        );
        if (provider == OAuthProvider.kimi) {
          expect(find.byType(SelectableText), findsOneWidget);
          expect(find.byType(TextField), findsNothing);
        } else {
          final field = find.byType(TextField);
          final input = tester.widget<TextField>(field);
          expect(input.obscureText, isTrue);
          expect(input.autocorrect, isFalse);
          expect(input.controller!.text, isEmpty);
          await tester.enterText(field, 'invalid');
        }
        final cancel = find.byKey(const ValueKey('account-cancel'));
        await tester.ensureVisible(cancel);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(button, findsOneWidget);
        expect(find.byType(TextField), findsNothing);
      }
      expect(service.attempts, hasLength(3));
    },
  );

  testWidgets('AI mounts inside the host navigator without auto-connecting', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final base = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('navo-pane-'),
    ))!;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => base.path,
        );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    void mock(String name) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getLanguages' || call.method == 'getEngines') {
          return <String>[];
        }
        if (call.method == 'create') {
          final id = (call.arguments as Map)['playerId'];
          mock('xyz.luan/audioplayers/events/$id');
        }
        return null;
      });
    }

    for (final name in [
      'xyz.luan/audioplayers',
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers.global/events',
      'flutter_tts',
    ]) {
      mock(name);
    }
    final vault = AccountAiVault(base, 1);
    var outbound = 0;
    var budgets = 0;
    var titleTest = false;
    final session = ClientSession(
      ClientAccess(
        paused: () => budgets == 0,
        directory: vault.data,
        namespace: vault.namespace,
        isCurrent: () => true,
        reserve: () {
          outbound++;
          return titleTest;
        },
      ),
      vault,
    );
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(session.open);
    Future<void> flushFrames(int count) async {
      for (var i = 0; i < count; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 64));
        final error = tester.takeException();
        if (error != null) fail(error.toString());
      }
    }

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KelivoPane(
              session: session,
              onReady: (_) async {},
              homeBuilder: (ctx, settings, home) => !settings.hasAnyActiveModel
                  ? ConnectModel(
                      settings: settings,
                      openProviders: KelivoPane.providers,
                      openBudget: () async {
                        budgets++;
                      },
                    )
                  : home,
            ),
          ),
        ),
      );
      for (
        var i = 0;
        i < 18 && find.byType(ConnectModel).evaluate().isEmpty;
        ++i
      ) {
        await flushFrames(10);
      }
      expect(find.byType(ConnectModel), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(outbound, 0);
      // No registered URL launcher in this fixture. A dismissed/failed
      // sign-in must leave the user's personal key form and budget intact.
      final signIn = find.byKey(const ValueKey('ai-connect-account'));
      expect(signIn, findsOneWidget);
      await tester.ensureVisible(signIn);
      await tester.tap(signIn);
      await flushFrames(10);
      expect(find.byType(OAuthLoginPanel), findsOneWidget);
      for (final id in ['chatgpt', 'grok', 'kimi', 'claude']) {
        expect(find.byKey(ValueKey('account-$id')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('personal-account-key')), findsNothing);
      expect(find.text('Claude Code'), findsOneWidget);
      Navigator.of(tester.element(find.byType(OAuthLoginPanel))).pop();
      await flushFrames(10);
      expect(find.byType(OAuthLoginPanel), findsNothing);
      expect(outbound, 0);
      final presets = find.byKey(const ValueKey('ai-provider'));
      await tester.ensureVisible(presets);
      await tester.tap(presets);
      await flushFrames(8);
      await tester.enterText(
        find.descendant(
          of: find.byType(NavoSearchField),
          matching: find.byType(TextField),
        ),
        'Xai',
      );
      await flushFrames(3);
      await tester.ensureVisible(find.text('xAI').last);
      await tester.tap(find.text('xAI').last);
      await flushFrames(10);
      expect(find.textContaining('api.x.ai'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('ai-key')),
        'never-forward-me',
      );
      await tester.ensureVisible(find.byIcon(Icons.list_alt_rounded));
      await tester.tap(find.byIcon(Icons.list_alt_rounded));
      await flushFrames(6);
      await tester.ensureVisible(find.byIcon(Icons.speed_rounded));
      await tester.tap(find.byIcon(Icons.speed_rounded));
      await flushFrames(6);
      expect(budgets, 1);
      expect(outbound, 0);
      await tester.ensureVisible(presets);
      await tester.tap(presets);
      await flushFrames(8);
      final custom = find.byKey(const ValueKey('ai-option-Custom'));
      await tester.ensureVisible(custom);
      await tester.tap(custom);
      await flushFrames(10);
      expect(find.byKey(const ValueKey('ai-endpoint')), findsOneWidget);
      expect(find.text('never-forward-me'), findsNothing);
      final endpoint = find.byKey(const ValueKey('ai-endpoint'));
      final keyField = find.byKey(const ValueKey('ai-key'));
      await tester.enterText(endpoint, 'https://test.invalid/v1');
      await tester.enterText(keyField, 'not-for-other-endpoints');
      await tester.enterText(endpoint, 'http://example.org/v1');
      expect(tester.widget<TextField>(keyField).controller!.text, isEmpty);
      await tester.enterText(find.byKey(const ValueKey('ai-model')), 'local');
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai-connect-start')),
      );
      await tester.tap(find.byKey(const ValueKey('ai-connect-start')));
      await flushFrames(5);
      expect(find.byType(ConnectModel), findsOneWidget);
      expect(outbound, 0);
      expect(tester.widget<TextField>(endpoint).focusNode!.hasFocus, isTrue);
      await tester.drag(endpoint, const Offset(0, 360));
      await flushFrames(8);
      await tester.tap(presets);
      await flushFrames(8);
      await tester.ensureVisible(find.text('OpenAI').last);
      await tester.tap(find.text('OpenAI').last);
      await flushFrames(8);
      final providers = KelivoPane.providers();
      await flushFrames(10);
      expect(KelivoPane.canPop, isTrue);
      await KelivoPane.pop();
      await flushFrames(9);
      await providers;
      expect(KelivoPane.canPop, isFalse);
      expect(find.byType(ConnectModel), findsOneWidget);
      expect(outbound, 0);
      await tester.enterText(find.byType(TextField).first, 'local-test-value');
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai-connect-start')),
      );
      await tester.tap(find.byKey(const ValueKey('ai-connect-start')));
      for (var i = 0; i < 16 && find.byType(HomePage).evaluate().isEmpty; ++i) {
        await flushFrames(8);
      }
      await flushFrames(12);
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(ConnectModel), findsNothing);
      expect(outbound, 0);

      final settings = tester
          .element(find.byType(HomePage))
          .read<SettingsProvider>();
      expect(settings.isTitleGenerationEnabled, isTrue);
      final vm = activeModelController[settings]!.debugViewModel;
      final chat = session.chat;
      final prompts = <String>[];
      var chatRequests = 0;
      final model = settings.currentModelId!;
      ChatInputSubmissionResult? submission;
      String? generated, offlineTitle;
      Object? titleError;
      StackTrace? titleTrace;
      var completed = false;
      await tester.runAsync(() async {
        unawaited(
          HttpOverrides.runWithHttpOverrides(() async {
            final server = await HttpServer.bind(
              InternetAddress.loopbackIPv4,
              0,
            );
            server.listen((request) async {
              final body = await utf8.decoder.bind(request).join();
              if (jsonDecode(body)['stream'] == true) {
                chatRequests++;
                request.response.headers.contentType = ContentType(
                  'text',
                  'event-stream',
                );
                request.response.write(
                  'data: {"choices":[{"index":0,"delta":{"content":"Trip plan"}}]}\n\ndata: [DONE]\n\n',
                );
                await request.response.close();
                return;
              }
              prompts.add(body);
              request.response.headers.contentType = ContentType.json;
              request.response.write(
                jsonEncode({
                  'choices': [
                    {
                      'message': {'role': 'assistant', 'content': '「西安旅游攻略」'},
                      'finish_reason': 'stop',
                    },
                  ],
                }),
              );
              await request.response.close();
            });
            try {
              titleTest = true;
              final provider = settings.currentModelProvider!;
              await settings.setProviderConfig(
                provider,
                settings
                    .getProviderConfig(provider)
                    .copyWith(
                      baseUrl: 'http://127.0.0.1:${server.port}/v1',
                      apiKey: 'local-title-test',
                    ),
              );
              submission = await vm.sendMessage(
                const ChatInputData(text: '请帮我规划西安三日游'),
              );
              final c = vm.currentConversation!;
              for (
                var n = 0;
                n < 150 &&
                    (chatRequests == 0 ||
                        chat.getConversation(c.id)?.title != '西安旅游攻略');
                n++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 30));
              }
              generated = chat.getConversation(c.id)?.title;
              await vm.debugMaybeGenerateTitleFor(c.id);
              await settings.disableTitleGeneration();
              final offline = await chat.createConversation(title: 'New Chat');
              await chat.addMessage(
                conversationId: offline.id,
                role: 'user',
                content: '请帮我优化 Flutter 性能',
              );
              await vm.debugMaybeGenerateTitleFor(offline.id);
              offlineTitle = chat.getConversation(offline.id)?.title;
            } finally {
              titleTest = false;
              await server.close(force: true);
            }
          }, _LocalTitleHttp()).then<void>(
            (_) => completed = true,
            onError: (Object e, StackTrace s) {
              titleError = e;
              titleTrace = s;
              completed = true;
            },
          ),
        );
      });
      for (var i = 0; i < 400 && !completed; i++) {
        await flushFrames(1);
      }
      if (titleError != null)
        Error.throwWithStackTrace(titleError!, titleTrace!);
      expect(completed, isTrue, reason: 'Title generation stalled');
      expect(submission, ChatInputSubmissionResult.sent);
      expect(chatRequests, 1);
      expect(prompts, hasLength(1));
      expect(prompts.single, contains(model));
      expect(prompts.single, contains('规划西安三日游'));
      expect(generated, '西安旅游攻略');
      expect(offlineTitle, '优化 Flutter 性能');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      var closed = false;
      unawaited(session.close().whenComplete(() => closed = true));
      // SQLite shutdown runs on a real isolate. Keep pumping the widget zone
      // until shutdown completes before removing its directory.
      for (var i = 0; i < 750 && !closed; ++i) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(closed, isTrue, reason: 'AI session did not close within 15s');
      await tester.runAsync(() => base.delete(recursive: true));
    }
  });
}
