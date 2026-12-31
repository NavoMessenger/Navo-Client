import 'package:navo/ai/telegram/runtime.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:Kelivo/core/providers/mcp_provider.dart' show McpServerConfig;
import 'package:Kelivo/core/providers/settings_provider.dart'
    show ProviderConfig, SettingsProvider;
import 'package:Kelivo/core/services/backup/local_snapshot_schedule.dart';
import 'package:Kelivo/core/services/skills/skills_service.dart';
import 'package:Kelivo/desktop/desktop_settings_page.dart';
import 'package:Kelivo/features/home/pages/home_page.dart' show HomePage;
import 'package:Kelivo/features/settings/search/settings_search_index.dart';
import 'package:Kelivo/features/settings/search/settings_search_navigation.dart';
import 'package:Kelivo/l10n/app_localizations.dart' as embedded;
import 'package:Kelivo/l10n/app_localizations_zh.dart';
import 'package:Kelivo/main.dart' show ClientPage, KelivoPane;
import 'package:Kelivo/navo/access.dart';
import 'package:Kelivo/navo/display_labels.dart';
import 'package:Kelivo/navo/host_localizations.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/ai/ai_assistant_view.dart';
import 'package:navo/ai/client/client_store.dart';
import 'package:navo/ai/client/connect_model.dart';
import 'package:navo/ai/client/shortcuts.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/settings/app_lock_controller.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedIn extends ChangeNotifier implements AccountStore {
  @override
  bool get startupSelectionResolved => true;
  @override
  bool get hasPendingAdd => false;
  @override
  int get activeSlot => 2;
  @override
  AccountSummary get activeSummary =>
      AccountSummary(slot: 2, userId: 1, name: 'Test', phone: '');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Navo labels preserve previously saved identifiers and snapshots', () {
    final mcp = McpServerConfig.fromJson({
      'transport': 'inmemory',
      'id': 'kelivo_fetch',
      'name': '@kelivo/fetch',
    });
    expect(mcp.id, 'kelivo_fetch');
    expect(mcp.name, '@navo/fetch');
    expect(SettingsProvider.isBuiltInProvider('KelivoIN'), isFalse);
    final cfg = ProviderConfig.defaultsFor('KelivoIN');
    final restored = ProviderConfig.fromJson({
      ...cfg.toJson(),
      'name': 'KelivoIN',
    });
    expect(restored.name, 'api.psycheas.top');
    expect(restored.baseUrl, cfg.baseUrl);
    expect(restored.id, 'KelivoIN');
    final date = DateTime.utc(2026, 12, 27);
    final snapshot = LocalSnapshotPaths.fileNameFor(date);
    expect(snapshot, startsWith('navo-snapshot-'));
    for (final name in [snapshot, snapshot.replaceFirst('navo-', 'kelivo-')]) {
      expect(LocalSnapshotPaths.createdAtFromFileName(name), date);
    }
  });

  testWidgets('embedded AI screens follow the eight Navo languages', (
    tester,
  ) async {
    const titles = [
      '设置',
      '設定',
      '設定',
      '설정',
      'Settings',
      'Réglages',
      'Ajustes',
      'Einstellungen',
    ];
    for (final (i, locale) in AppLocalizations.supportedLocales.indexed) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(locale),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            NavoAiDelegate(),
            ...embedded.AppLocalizations.localizationsDelegates,
          ],
          home: Builder(
            builder: (context) {
              final language = embedded.AppLocalizations.of(context)!;
              return Scaffold(
                body: ListView(
                  children: [
                    Text(language.settingsPageTitle),
                    Text(language.titleForLocale),
                    Text(language.chatInputBarHint),
                    Text(language.settingsPageWorkspace),
                    Text(language.temporaryChatTitle),
                    Text(navoLogNote(context, true)),
                  ],
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(titles[i]), findsOneWidget, reason: locale.toString());
      if (locale.languageCode != 'en') {
        expect(
          find.text('Temporary Chat'),
          findsNothing,
          reason: locale.toString(),
        );
        expect(find.text('New Chat'), findsNothing, reason: locale.toString());
      }
      expect(tester.takeException(), isNull);
    }
  });

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    test('Settings groups, aliases and search visibility on $platform', () {
      final l = AppLocalizationsZh();
      final index = SettingsSearchIndex(
        l,
        platform: platform,
        budgetLabel: '今日请求',
      );
      expect(index.search('请求上限').where((r) => r.id == 'navoBudget'), isEmpty);
      expect(index.search('今日请求').first.id, 'navoBudget');
      expect(index.search('工具授权').first.id, 'navoAssistantMcp');
      expect(AiSection.values.map((g) => g.title(l)), [
        '账号与模型',
        '助手',
        '聊天',
        '记忆',
        '工具与技能',
        '数据与隐私',
      ]);
      expect(
        index.search('MCP').map((item) => item.destination),
        containsAll([
          SettingsSearchDestination.assistant,
          SettingsSearchDestination.mcp,
        ]),
      );
      expect(index.search('账号登录').first.id, 'navoLogin');
      expect(index.search('供应商').map((item) => item.id), contains('providers'));
      expect(
        index.search('翻译').map((item) => item.id),
        contains('navoTranslate'),
      );
      expect(
        index.entries.any(
          (i) => i.destination == SettingsSearchDestination.logs,
        ),
        isFalse,
      );
      expect(
        index.entries.any(
          (i) => i.destination == SettingsSearchDestination.hotkeys,
        ),
        platform == TargetPlatform.windows || platform == TargetPlatform.macOS,
      );
      for (final query in ['颜色模式', '网络代理', 'Kelivo', '赞助', '网络代理设置', '主题颜色']) {
        expect(index.search(query), isEmpty, reason: query);
      }
      for (final item in [...index.entries, ...index.suggestions]) {
        expect(item.destination.availableInNavo, isTrue);
        expect(
          item.id,
          isNot(
            isIn([
              'theme',
              'colorMode',
              'themeAdvanced',
              'networkProxy',
              'about',
              'sponsor',
              'displaySettingsPageLanguageTitle',
              'desktopAutostartTitle',
              'macosDockIconFollowsAppearance',
            ]),
          ),
        );
        expect(
          item.path,
          contains(item.destination.section.title(l)),
          reason: item.id,
        );
      }
    });
  }

  testWidgets('shortcuts remain reachable on a small phone with larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final value in AppLocalizations.supportedLocales) {
      final locale = value.toString();
      final old = Intl.defaultLocale;
      Intl.defaultLocale = locale;
      try {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(locale),
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(1.8),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: AiClientShortcuts(
                    history: "History",
                    map: "Map",
                    paused: false,
                    count: 800,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final last = find.byKey(const ValueKey('ai-shortcut-settings'));
        await tester.ensureVisible(last);
        await tester.pumpAndSettle();
        expect(last.hitTestable(), findsOneWidget, reason: locale);
        expect(tester.takeException(), isNull, reason: locale);
      } finally {
        Intl.defaultLocale = old;
      }
    }
  });

  testWidgets(
    'Navo shell exposes the personal setup and can pause before a request',
    (tester) async {
      const output = String.fromEnvironment('NAVO_UI_PREVIEW_DIR');
      final locale = Intl.defaultLocale;
      Intl.defaultLocale = 'zh_CN';
      addTearDown(() => Intl.defaultLocale = locale);
      final apple = defaultTargetPlatform == TargetPlatform.iOS;
      final mobileSize = apple ? const Size(414, 896) : const Size(360, 720);
      final desktopTarget = apple
          ? TargetPlatform.macOS
          : TargetPlatform.windows;
      tester.view.physicalSize = mobileSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final scope = LocalAccountScope.forTesting(prefs, 2);
      final summary = SummaryController(prefs, scope: scope);
      final accounts = _SignedIn();
      addTearDown(accounts.dispose);
      addTearDown(scope.dispose);
      addTearDown(summary.dispose);
      final base = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('navo-ai-host-'),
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
          if (call.method == 'getLanguages' || call.method == 'getEngines')
            return <String>[];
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
      if (output.isNotEmpty && Platform.isMacOS) {
        await tester.runAsync(() async {
          for (final (family, file) in [
            ('Preview', 'SFNS.ttf'),
            ('Han', 'STHeiti Light.ttc'),
            ('monospace', 'SFNSMono.ttf'),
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
      final key = GlobalKey();
      final palette = AppColors.light;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<AccountStore>.value(value: accounts),
              ChangeNotifierProvider.value(value: summary),
              ChangeNotifierProvider(create: (_) => ThemeController(prefs)),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: const Locale.fromSubtags(
                languageCode: 'zh',
                scriptCode: 'Hans',
              ),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              theme: navoComponentTheme(
                ThemeData(
                  colorScheme: navoColorScheme(palette, Brightness.light),
                  extensions: [palette],
                  scaffoldBackgroundColor: palette.background,
                  fontFamily: 'Preview',
                  fontFamilyFallback: const ['Han'],
                ),
              ),
              home: AiAssistantView(onBack: () {}),
            ),
          ),
        ),
      );
      Future<void> tick() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      for (
        var i = 0;
        i < 1600 && find.byType(ConnectModel).evaluate().isEmpty;
        i++
      ) {
        await tick();
      }
      expect(find.byType(ConnectModel), findsOneWidget);
      expect(find.text(AppStrings.t('aiAssistantTitle')), findsOneWidget);
      expect(find.text(AppStrings.t('aiClientInsert')), findsNothing);
      expect(summary.aiUsageRequests, 0);
      await tester.pumpAndSettle();
      Future<void> preview(String name) async {
        if (output.isEmpty) return;
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          await File(
            '$output/$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await preview('ai-connect');
      await tester.tap(find.byKey(const ValueKey('ai-provider')));
      await tester.pumpAndSettle();
      await preview('ai-pick-provider');
      Navigator.of(
        tester.element(find.byKey(const ValueKey('ai-option-OpenAI'))),
      ).pop();
      await tester.pumpAndSettle();
      final account = find.byKey(const ValueKey('ai-connect-account'));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('ai-connect-start'))).dy,
        lessThan(tester.getTopLeft(account).dy),
      );
      expect(find.text(AppStrings.t('aiClientAccountLimits')), findsOneWidget);
      await tester.ensureVisible(account);
      await tester.tap(account);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.text(AppStrings.t('aiClientAccountLimits')),
        ),
        findsWidgets,
      );
      await preview('ai-accounts');
      expect(find.byKey(const ValueKey('personal-account-key')), findsNothing);
      expect(find.text('Claude Code'), findsOneWidget);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('account-chatgpt'))),
      ).pop();
      await tester.pumpAndSettle();
      expect(summary.aiUsageRequests, 0);
      await tester.tap(find.byIcon(Icons.speed_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.t('aiClientPause')));
      await tester.pumpAndSettle();
      expect(summary.aiRequestsPaused, isTrue);
      expect(summary.tryReserveAiRequest(), isFalse);
      expect(summary.aiUsageRequests, 0);
      for (final widget in [TextFormField, LinearProgressIndicator]) {
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(widget),
          ),
          findsNothing,
        );
      }
      await preview('ai-budget');
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'offline-test-value',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai-connect-start')),
      );
      await tester.tap(find.byKey(const ValueKey('ai-connect-start')));
      for (
        var i = 0;
        i < 900 && find.byType(HomePage).evaluate().isEmpty;
        i++
      ) {
        await tick();
      }
      expect(find.byType(HomePage), findsOneWidget);
      // The message window hydrates from a real SQLite isolate. Yield to the
      // event loop while the placeholder animates, including on a slow worker.
      Future<void> advance(int frames) async {
        for (var i = 0; i < frames; ++i) {
          await tick();
        }
      }

      await advance(200);
      expect(summary.aiUsageRequests, 0);
      final menu = find.byKey(const ValueKey('navo-ai-menu'));
      expect(menu, findsOneWidget);
      await preview('ai-home');
      await preview('ai-${defaultTargetPlatform.name}-home');
      final polish = find.byKey(const ValueKey('ai-starter-Rewrite'));
      expect(polish, findsOneWidget);
      await tester.tap(polish);
      await advance(15);
      final input = find.byWidgetPredicate(
        (widget) =>
            widget is EditableText &&
            widget.controller.text.contains(
              AppStrings.t('aiClientRewriteText'),
            ),
      );
      expect(input, findsOneWidget);
      expect(summary.aiUsageRequests, 0);
      final beforeBorrow = tester.widget<EditableText>(input).controller.value;
      await TelegramRuntime.load(summary);
      await tester.pump();
      expect(tester.widget<EditableText>(input).controller.value, beforeBorrow);
      expect(summary.aiUsageRequests, 0);
      await tester.tap(find.byKey(const ValueKey('ai-title-model')));
      await advance(25);
      expect(find.byKey(const ValueKey('ai-model-scope')), findsOneWidget);
      await preview('ai-scope');
      await KelivoPane.pop();
      await advance(20);
      expect(input, findsOneWidget);
      expect(summary.aiUsageRequests, 0);
      if (apple) {
        // Input menu is built in the host overlay, outside AI localizations.
        final field = tester.state<EditableTextState>(input);
        final material = MaterialLocalizations.of(field.context);
        final labels = embedded.AppLocalizations.of(field.context)!;
        final draft = field.widget.controller.text;
        await tester.tap(input);
        await advance(10);
        final render = field.renderEditable;
        final point = render.localToGlobal(
          render.getLocalRectForCaret(const TextPosition(offset: 2)).center,
        );
        await tester.longPressAt(point);
        await advance(12);
        final toolbar = find.byType(AdaptiveTextSelectionToolbar);
        expect(toolbar, findsOneWidget);
        final actions = tester
            .widget<AdaptiveTextSelectionToolbar>(toolbar)
            .buttonItems!;
        expect(
          actions.map((a) => a.label),
          contains(labels.chatInputBarInsertNewline),
        );
        await preview('ai-input-selection');
        await tester.tap(
          find.descendant(
            of: toolbar,
            matching: find.text(material.selectAllButtonLabel),
          ),
        );
        await advance(12);
        expect(field.widget.controller.selection.textInside(draft), draft);
        expect(field.widget.controller.text, draft);
        expect(summary.aiUsageRequests, 0);
      }
      await tester.enterText(input, '');
      FocusManager.instance.primaryFocus?.unfocus();
      await advance(14);

      await tester.tap(menu);
      await advance(22);
      expect(
        find.byKey(const ValueKey('ai-shortcut-settings')),
        findsOneWidget,
      );
      await preview('ai-menu');
      await tester.tap(find.textContaining(AppStrings.t('aiClientBudget')));
      await advance(30);
      expect(find.byType(AlertDialog), findsOneWidget);
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await advance(20);
      await tester.tap(menu);
      await advance(18);
      await tester.tap(find.byKey(const ValueKey('ai-shortcut-settings')));
      await advance(24);
      await tester.tap(find.byKey(const ValueKey('ai-setting-group-accounts')));
      await advance(24);
      await preview('ai-account-settings');
      await tester.tap(find.byKey(const ValueKey('ai-setting-login')));
      await advance(24);
      await preview('ai-account-login');
      expect(find.byKey(const ValueKey('account-chatgpt')), findsOneWidget);
      expect(summary.aiUsageRequests, 0);
      for (var n = 0; n < 3; n++) {
        await KelivoPane.pop();
        await advance(20);
      }
      expect(KelivoPane.canPop, isFalse);
      final paths = <ClientPage, List<String>>{
        ClientPage.assistants: ['group-assistants'],
        ClientPage.translate: ['group-chat', 'translate'],
        ClientPage.memory: ['group-memory', 'memory'],
        ClientPage.instructions: ['group-tools', 'instructionInjection'],
        ClientPage.workspace: ['group-tools', 'workspace'],
        ClientPage.skills: ['group-tools', 'skills'],
        ClientPage.stats: ['group-accounts', 'stats'],
        ClientPage.backups: ['group-data', 'backup'],
        ClientPage.mcp: ['group-tools', 'mcp'],
      };
      expect(paths.keys, unorderedEquals(ClientPage.values));
      for (final page in ClientPage.values) {
        await tester.tap(menu);
        await advance(18);
        await tester.tap(find.byKey(const ValueKey('ai-shortcut-settings')));
        await advance(32);
        if (page == ClientPage.assistants) {
          expect(
            find.byKey(const ValueKey('ai-setting-group-advanced')),
            findsNothing,
          );
          await preview('ai-settings');
          await preview('ai-${defaultTargetPlatform.name}-settings');
          expect(
            find.byKey(const ValueKey('ai-setting-group-accounts')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('ai-setting-mcp')), findsNothing);
        }
        for (final id in paths[page]!) {
          final entry = find.byKey(ValueKey('ai-setting-$id'));
          await tester.ensureVisible(entry);
          await advance(10);
          await tester.tap(entry);
          await advance(32);
          if (id == 'group-tools' && page == ClientPage.instructions) {
            for (final key in [
              'colorMode',
              'theme',
              'networkProxy',
              'docs',
              'about',
            ]) {
              expect(find.byKey(ValueKey('ai-setting-$key')), findsNothing);
            }
            await preview('ai-tools');
          }
        }
        expect(KelivoPane.canPop, isTrue, reason: page.name);
        expect(tester.takeException(), isNull, reason: page.name);
        if (page == ClientPage.skills) {
          final service = tester
              .element(find.byType(HomePage, skipOffstage: false))
              .read<SkillsService>();
          for (var n = 0; n < 500 && service.skills.isEmpty; n++) {
            await tick();
          }
          expect(
            service.skills.map((s) => s.record.id),
            containsAll(['skill-creator', 'visualize']),
          );
        }
        await preview('ai-' + page.name);
        for (var i = 0; i <= paths[page]!.length; i++) {
          expect(KelivoPane.canPop, isTrue, reason: page.name);
          await KelivoPane.pop();
          await advance(20);
        }
        expect(KelivoPane.canPop, isFalse, reason: page.name);
      }
      expect(summary.aiUsageRequests, 0);
      final resultIndex = SettingsSearchIndex(
        AppLocalizationsZh(),
        platform: TargetPlatform.iOS,
        budgetLabel: '今日请求',
      );
      unawaited(
        openMobileSettingsSearchResult(
          tester.element(find.byType(HomePage)),
          resultIndex.search('工具授权').first,
        ),
      );
      await advance(24);
      expect(
        find.byKey(const ValueKey('ai-assistant-section-mcp')),
        findsOneWidget,
      );
      await preview('ai-assistant-permission');
      await KelivoPane.pop();
      await advance(20);
      await openMobileSettingsSearchResult(
        tester.element(find.byType(HomePage)),
        resultIndex.search('今日请求').first,
      );
      await advance(20);
      expect(find.byType(AlertDialog), findsOneWidget);
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await advance(20);
      expect(summary.aiUsageRequests, 0);
      // Exercise the real desktop pane and its inherited session on both
      // sides of the list/detail breakpoint, without opening a user profile.
      final nested = Navigator.of(tester.element(find.byType(HomePage)));
      tester.view.physicalSize = apple
          ? const Size(1180, 800)
          : const Size(1280, 768);
      await advance(18);
      unawaited(
        nested.push<void>(
          MaterialPageRoute(
            builder: (context) => Theme(
              data: Theme.of(context).copyWith(platform: desktopTarget),
              child: const DesktopSettingsPage(),
            ),
          ),
        ),
      );
      await advance(24);
      final login = find.byKey(const ValueKey('ai-desktop-login'));
      expect(login, findsOneWidget);
      expect(find.text('KelivoIN'), findsNothing);
      await preview('ai-desktop');
      await preview('ai-${desktopTarget.name}-settings');
      await tester.tap(login);
      await advance(20);
      expect(find.byKey(const ValueKey('account-chatgpt')), findsOneWidget);
      await KelivoPane.pop();
      await advance(20);
      tester.view.physicalSize = const Size(460, 720);
      await advance(18);
      expect(login, findsOneWidget);
      await tester.tap(find.text('供应商').first);
      await advance(20);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('供应商'), findsOneWidget);
      await preview('ai-compact-detail');
      final paneBack = find.byKey(const ValueKey('desktop-pane-back'));
      expect(paneBack, findsOneWidget);
      await tester.tap(paneBack);
      await advance(20);
      expect(login, findsOneWidget);
      expect(summary.aiUsageRequests, 0);
      await KelivoPane.pop();
      await advance(20);
      tester.view.physicalSize = mobileSize;
      await advance(20);
      final previous = ClientAccess.current;
      final lock = AppLockController.shared;
      await lock.setPin('9923');
      await lock.setDecoyPin('1113');
      lock.lock();
      expect(previous.valid, isFalse);
      await tester.pump();
      expect(find.byType(ConnectModel), findsNothing);
      expect(lock.verifyPin('1113'), isTrue);
      await tester.pump();
      expect(find.byType(ConnectModel), findsNothing);
      expect(ClientAccess.active, isNull);
      expect(find.byType(HomePage), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(lock.verifyPin('9923'), isTrue);
      await lock.disable();
      bool drained = false;
      unawaited(
        AccountAiVault.beforeDelete!(2).whenComplete(() => drained = true),
      );
      for (var i = 0; i < 120 && !drained; ++i) {
        await tick();
      }
      expect(drained, isTrue);
      await tester.runAsync(() => base.delete(recursive: true));
    },
    // Start with a fixed platform for the entire navigation stack. Changing it
    // on a mounted scroll view also replaces the engine's semantics tree.
    variant: const bool.fromEnvironment('NAVO_TEST_APPLE_LAYOUT')
        ? TargetPlatformVariant.only(TargetPlatform.iOS)
        : TargetPlatformVariant.only(TargetPlatform.android),
  );
}
