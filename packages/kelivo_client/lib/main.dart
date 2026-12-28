import 'features/media/providers/media_creation_controller.dart';
import 'features/side_panel/desktop_side_panel_controller.dart';
import 'package:Kelivo/core/services/sandbox/workspace_channel.dart';
import 'package:Kelivo/core/providers/external_mounts_provider.dart';
import 'package:Kelivo/core/services/sandbox/environment_dependencies.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show debugPrint;
// Adapted from Kelivo main.dart. Navo owns startup, the account and window.
import 'dart:async';
import 'navo/session.dart';
import 'features/provider/pages/providers_page.dart';
import 'features/settings/pages/settings_page.dart';
import 'navo/navigation.dart';
import 'features/assistant/pages/assistant_settings_page.dart';
import 'features/translate/pages/translate_page.dart';
import 'features/settings/pages/memory_settings_page.dart';
import 'features/workspace/pages/skills_page.dart';
import 'features/workspace/pages/workspace_settings_page.dart';
import 'features/instruction_injection/pages/instruction_injection_page.dart';
import 'features/stats/pages/stats_page.dart';
import 'features/backup/pages/backup_page.dart';
import 'features/mcp/pages/mcp_page.dart';

import 'l10n/app_localizations.dart';
import 'navo/host_localizations.dart';
import 'features/home/pages/home_page.dart';
import 'package:flutter/services.dart';
import 'desktop/desktop_home_page.dart';
import 'desktop/desktop_startup_service.dart';
// import 'package:logging/logging.dart' as logging;
// Theme is now managed in SettingsProvider
import 'theme/theme_factory.dart';
import 'theme/palettes.dart';
import 'package:provider/provider.dart';
import 'core/providers/user_provider.dart';
import 'core/providers/settings_provider.dart';
import 'core/providers/mcp_provider.dart';
import 'core/providers/tts_provider.dart';
import 'core/providers/asr_provider.dart';
import 'core/providers/assistant_provider.dart';
import 'core/providers/message_favorites_provider.dart';
import 'features/search/controllers/conversation_search_controller.dart';
import 'core/providers/tag_provider.dart';
import 'core/providers/update_provider.dart';
import 'core/providers/quick_phrase_provider.dart';
import 'core/providers/instruction_injection_provider.dart';
import 'core/providers/instruction_injection_group_provider.dart';
import 'core/providers/world_book_provider.dart';
import 'core/providers/memory_provider.dart';
import 'core/providers/memory_provider_v2.dart';
import 'core/providers/backup_provider.dart';
import 'core/providers/local_snapshot_provider.dart';
import 'features/backup/local_snapshot_scheduler.dart';
import 'features/backup/external_backup_auto_scheduler.dart';
import 'core/providers/external_backup_auto_provider.dart';
import 'core/services/backup/backup_secure_password_store.dart';
import 'core/services/memory/memory_pipeline.dart';
import 'core/services/memory/memory_repository.dart';
import 'core/providers/s3_backup_provider.dart';
import 'core/providers/backup_reminder_provider.dart';
import 'core/providers/hotkey_provider.dart';
import 'core/providers/workspace_provider.dart';
import 'core/services/workspace/workspace_binding_actions.dart';
import 'core/providers/environment_provider.dart';
import 'features/workspace/pages/environment_page.dart';
import 'features/workspace/pages/workspaces_page.dart';
import 'features/workspace/terminal/open_terminal.dart';
import 'features/workspace/widgets/files/conversation_files_panel.dart';
import 'features/workspace/workspace_navigation.dart';
import 'core/services/sandbox/environment_manager.dart';
import 'core/services/sandbox/mirror_service.dart';
import 'core/services/skills/skills_service.dart';
import 'core/services/workspace/tool_run_registry.dart';
import 'core/services/workspace/workspace_runtime.dart';
import 'core/services/workspace/workspace_runtime_bootstrap.dart';
import 'features/workspace/terminal/terminal_session_manager.dart';
import 'core/database/extension_entity_store.dart';
import 'core/database/business_preferences.dart';
import 'core/database/business_repository.dart';
import 'core/services/backup/backup_activity.dart';
import 'core/services/backup/local_snapshot_schedule.dart';
import 'core/services/chat/chat_service.dart';
import 'features/home/services/context_usage_service.dart';
import 'core/services/mcp/mcp_tool_service.dart';
import 'features/home/services/ask_user_interaction_service.dart';
import 'features/home/services/tool_approval_service.dart';
import 'utils/app_directories.dart';
import 'shared/widgets/app_overlays.dart';
import 'shared/widgets/snackbar.dart';
import 'dart:io'
    show Directory; // kept for global override usage inside provider
import 'features/home/controllers/chat_actions.dart';
import 'core/models/workspace_binding.dart';
import 'core/services/browser/browser_workspace_resources.dart';
import 'core/services/workspace/workspace_file_access.dart';
import 'core/services/workspace/workspace_paths.dart';
import 'core/services/conversation_tool_permissions.dart';

final RouteObserver<ModalRoute<dynamic>> routeObserver =
    RouteObserver<ModalRoute<dynamic>>();

void _wireWorkspaceServices(BuildContext ctx) {
  try {
    final chat = ctx.read<ChatService>();
    final workspaces = ctx.read<WorkspaceProvider>();
    final assistants = ctx.read<AssistantProvider>();
    Future<Directory>? storageSkills;
    BrowserWorkspaceResources.instance.bindingForSession = (sessionId) {
      final conversation = chat.getConversation(sessionId);
      return conversation == null
          ? null
          : '${WorkspaceBinding.fromExtras(conversation.extras).workspaceId}\n${conversation.assistantId}';
    };
    BrowserWorkspaceResources
        .instance
        .authorizeData = (sessionId, relativePath, write) async {
      if (!ctx.mounted) throw StateError('browser_workspace_not_bound');
      final mounts = ctx.read<ExternalMountsProvider>();
      final conversation = chat.getConversation(sessionId);
      final state = ConversationToolPermissions.forChat(chat).read(sessionId);
      final workspace = state?.workspaceId == null
          ? null
          : workspaces.byId(state!.workspaceId!);
      if (conversation == null || workspace == null) {
        throw StateError('browser_workspace_not_bound');
      }
      final tool = write ? 'write_file' : 'read_file';
      final root = await workspaces.hostRootFor(workspace);
      final skills = await (storageSkills ??=
          AppDirectories.getSkillsDirectory());
      await mounts.loaded;
      // Uses the existing path-zone rules without starting a shell/VM or
      // repeatedly resolving directory bookmarks for each auto-save.
      final paths = WorkspacePaths.sandboxed(
        workspaceHostRoot: root,
        sessionHostDir: (await AppDirectories.sessionDir(
          conversation.fileSessionId,
        )).path,
        skillsHostDir: skills.path,
        externalMounts: mounts.activeMounts,
      );
      await WorkspaceFileAccess(
        paths: paths,
        arguments: const {},
        permission: ToolCallPermission(
          toolName: tool,
          toolCallId: '',
          conversationId: sessionId,
          workspaceId: workspace.id,
          assistantId: state!.assistantId,
          readState: () =>
              ConversationToolPermissions.forChat(chat).read(sessionId),
          isEnabled: () =>
              workspaces.byId(workspace.id)?.isToolEnabled(tool) == true,
        ),
      ).resolve(relativePath, paths.modelRoot, write: write);
    };
    BrowserWorkspaceResources.instance.rootForSession = (sessionId) async {
      await workspaces.loaded;
      final conversation = chat.getConversation(sessionId);
      if (conversation == null) return null;
      final binding = WorkspaceBinding.fromExtras(conversation.extras);
      final workspace = binding.workspaceId == null
          ? null
          : workspaces.byId(binding.workspaceId!);
      if (workspace == null) return null;
      return Directory(await workspaces.hostRootFor(workspace));
    };
    BrowserWorkspaceResources.instance.sessionRootForSession =
        (sessionId) async {
          final conversation = chat.getConversation(sessionId);
          if (conversation == null) return null;
          return AppDirectories.sessionDir(conversation.fileSessionId);
        };
    chat.newConversationExtras = (assistantId) {
      if (assistantId == null) {
        return const <String, dynamic>{};
      }
      return workspaceExtrasForNewConversation(
        assistant: assistants.getById(assistantId),
        workspaceById: workspaces.byId,
      );
    };
    WorkspaceNavigation.onOpenEnvironmentPage = openEnvironmentPage;
    WorkspaceNavigation.onOpenTerminal = (navContext, {command}) {
      openTerminal(
        navContext,
        conversationId: chat.currentConversationId,
        command: command,
      );
    };
    WorkspaceNavigation.onOpenWorkspaceFiles = (navContext, {path}) {
      final id = chat.currentConversationId;
      if (id != null) {
        showConversationFilesPanel(navContext, conversationId: id);
      } else {
        Navigator.of(
          navContext,
        ).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage()));
      }
    };
  } catch (_) {}
}

class _WorkspaceStackHolder extends ChangeNotifier {
  EnvironmentManager? environmentManager;
  MirrorService? mirrors;
  EnvironmentDependencies? dependencies;

  void apply(WorkspaceStack stack) {
    environmentManager = stack.environmentManager;
    mirrors = stack.mirrors;
    dependencies = stack.dependencies;
    notifyListeners();
  }
}

enum ClientPage {
  assistants,
  translate,
  memory,
  skills,
  workspace,
  instructions,
  stats,
  backups,
  mcp,
}

final class KelivoPane extends StatelessWidget {
  static Future<void> open(ClientPage page) async {
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => switch (page) {
          ClientPage.assistants => const AssistantSettingsPage(),
          ClientPage.translate => const TranslatePage(),
          ClientPage.memory => const MemorySettingsPage(),
          ClientPage.skills => const SkillsPage(),
          ClientPage.workspace => const WorkspaceSettingsPage(),
          ClientPage.instructions => const InstructionInjectionPage(),
          ClientPage.stats => const StatsPage(),
          ClientPage.backups => const BackupPage(),
          ClientPage.mcp => const McpPage(),
        },
      ),
    );
  }

  const KelivoPane({
    super.key,
    required this.session,
    required this.onReady,
    required this.homeBuilder,
  });

  final ClientSession session;
  final Future<void> Function(SettingsProvider) onReady;
  final Widget Function(BuildContext, SettingsProvider, Widget) homeBuilder;

  static Future<void> providers() async {
    await rootNavigatorKey.currentState?.push<void>(
      MaterialPageRoute(builder: (_) => const ProvidersPage()),
    );
  }

  static Future<void> settings() async {
    await rootNavigatorKey.currentState?.push<void>(
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
  }

  static bool get canPop => rootNavigatorKey.currentState?.canPop() ?? false;
  static Future<bool> pop() async =>
      await rootNavigatorKey.currentState?.maybePop() ?? false;

  @override
  Widget build(BuildContext context) {
    final databaseLease = session.lease;
    final businessPreferences = session.preferences;
    final chatService = session.chat;
    final mediaRunner = session.media;
    final appDataDirectory = session.access.directory;
    return MultiProvider(
      providers: [
        Provider<BusinessRepository>.value(
          value: databaseLease.businessRepository,
        ),
        Provider<BusinessPreferences>.value(value: businessPreferences),
        ChangeNotifierProvider(
          create: (_) => UserProvider(preferences: businessPreferences),
        ),
        ChangeNotifierProvider.value(value: chatService),
        ChangeNotifierProvider(create: (_) => McpToolService()),
        ChangeNotifierProvider(create: (_) => ToolApprovalService()),
        ChangeNotifierProvider(create: (_) => AskUserInteractionService()),
        ChangeNotifierProvider(
          create: (ctx) => AssistantProvider(
            preferences: businessPreferences,
            chatService: ctx.read<ChatService>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) => ConversationSearchController(
            chatService: ctx.read<ChatService>(),
            assistantProvider: ctx.read<AssistantProvider>(),
            businessPreferences: businessPreferences,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              MessageFavoritesProvider(databaseLease.chatRepository.favorites),
        ),
        ChangeNotifierProvider(
          create: (ctx) {
            final assistants = ctx.read<AssistantProvider>();
            DesktopSidePanelController.instance.bindPreferences(
              businessPreferences,
            );
            if (DesktopStartupService.isDesktop) {
              DesktopSidePanelController.instance.bindChat(chatService);
            }
            final settings = SettingsProvider(
              businessPreferences,
              mediaOutputsSaved: mediaRunner.mediaOutputsSaved,
              backupPasswordStore: BackupSecurePasswordStore(
                namespace: session.access.namespace,
              ),
              onProviderModelsRetired:
                  assistants.clearModelSelectionsForProvider,
            );
            return settings;
          },
        ),
        ChangeNotifierProvider.value(value: mediaRunner),
        ChangeNotifierProvider(
          create: (context) => MediaCreationController(
            runner: mediaRunner,
            settings: context.read<SettingsProvider>(),
            preferences: businessPreferences,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              InstructionInjectionProvider(preferences: businessPreferences),
        ),
        ChangeNotifierProvider(
          create: (_) => WorldBookProvider(preferences: businessPreferences),
        ),
        ChangeNotifierProvider(
          create: (_) => MemoryProviderV2(
            repository: MemoryRepository(businessPreferences),
            chatRepository: databaseLease.chatRepository,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => TagProvider(preferences: businessPreferences),
        ),
        ChangeNotifierProvider(
          create: (_) => TtsProvider(preferences: businessPreferences),
        ),
        ChangeNotifierProvider(
          create: (ctx) =>
              AsrProvider(settingsProvider: ctx.read<SettingsProvider>()),
        ),
        ChangeNotifierProvider(create: (_) => UpdateProvider()),
        ChangeNotifierProvider(
          create: (_) => QuickPhraseProvider(preferences: businessPreferences),
        ),
        ChangeNotifierProvider(
          create: (_) => InstructionInjectionGroupProvider(
            preferences: businessPreferences,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => MemoryProvider(preferences: businessPreferences),
        ),
        Provider<ExtensionEntityStore>.value(
          value: databaseLease.extensionEntityStore,
        ),
        if (WorkspaceChannel.isSupportedPlatform)
          ChangeNotifierProvider(
            lazy: false,
            create: (ctx) =>
                ExternalMountsProvider(store: ctx.read<ExtensionEntityStore>()),
          ),
        ChangeNotifierProvider(
          create: (ctx) => WorkspaceProvider(
            store: ctx.read<ExtensionEntityStore>(),
            assistants: ctx.read<AssistantProvider>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) => SkillsService(
            store: ctx.read<ExtensionEntityStore>(),
            bundledAssets: rootBundle,
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) => EnvironmentProvider(
            preferences: businessPreferences,
            proxySettings: WorkspaceChannel.isSupportedPlatform
                ? ctx.read<SettingsProvider>()
                : null,
          ),
        ),
        ChangeNotifierProvider(create: (_) => _WorkspaceStackHolder()),
        ChangeNotifierProvider(
          create: (ctx) {
            final provider = WorkspaceRuntimeProvider();
            final extras = ctx.read<_WorkspaceStackHolder>();
            final env = ctx.read<EnvironmentProvider>();
            provider.initialization = (() async {
              try {
                final stack = await createWorkspaceStack(env: env);
                applyWorkspaceStack(provider, stack);
                extras.apply(stack);
              } catch (error, stackTrace) {
                debugPrint(
                  'Failed to create workspace stack: $error\n$stackTrace',
                );
              }
            })();
            unawaited(provider.initialization);
            return provider;
          },
        ),
        ChangeNotifierProvider(
          create: (ctx) => McpProvider(
            preferences: businessPreferences,
            workspaceRuntime: ctx.read<WorkspaceRuntimeProvider>(),
            environment: ctx.read<EnvironmentProvider>(),
            workspaces: ctx.read<WorkspaceProvider>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) => ContextUsageService(
            chatService: ctx.read<ChatService>(),
            settings: ctx.read<SettingsProvider>(),
            assistants: ctx.read<AssistantProvider>(),
            instructions: ctx.read<InstructionInjectionProvider>(),
            worldBooks: ctx.read<WorldBookProvider>(),
            memories: ctx.read<MemoryProviderV2>(),
            toolChanges: ctx.read<McpProvider>(),
          ),
        ),
        ProxyProvider<_WorkspaceStackHolder, EnvironmentManager?>(
          update: (_, extras, __) => extras.environmentManager,
        ),
        ProxyProvider<_WorkspaceStackHolder, MirrorService?>(
          update: (_, extras, __) => extras.mirrors,
        ),
        ListenableProxyProvider<
          _WorkspaceStackHolder,
          EnvironmentDependencies?
        >(update: (_, extras, __) => extras.dependencies),
        ChangeNotifierProvider(create: (_) => ToolRunRegistry()),
        ChangeNotifierProvider(
          create: (ctx) {
            final environment = ctx.read<EnvironmentProvider>();
            return TerminalSessionManager(
              loadEnvironment: () async =>
                  (await environment.loadExecutionConfig()).variables,
            );
          },
        ),
        Provider<MemoryPipelineService>(
          create: (ctx) {
            final memoryV2 = ctx.read<MemoryProviderV2>();
            return MemoryPipelineService(
              chatService: ctx.read<ChatService>(),
              repository: memoryV2.repository,
              chatRepository: memoryV2.chatRepository,
              settings: () => ctx.read<SettingsProvider>(),
              assistants: () => ctx.read<AssistantProvider>(),
              memoryV2: () => ctx.read<MemoryProviderV2>(),
            );
          },
        ),
        ChangeNotifierProvider(
          create: (ctx) {
            final settings = ctx.read<SettingsProvider>();
            return BackupReminderProvider(
              preferences: businessPreferences,
              onDisabled: () async {
                if (settings.autoBackupEnabled) {
                  await settings.setAutomaticBackup(false);
                }
              },
            );
          },
        ),
        // Desktop hotkeys provider
        ChangeNotifierProvider(create: (_) => HotkeyProvider()),
        ChangeNotifierProvider(
          create: (ctx) => BackupProvider(
            chatService: ctx.read<ChatService>(),
            businessRepository: databaseLease.businessRepository,
            businessPreferences: businessPreferences,
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) => S3BackupProvider(
            chatService: ctx.read<ChatService>(),
            businessRepository: databaseLease.businessRepository,
            businessPreferences: businessPreferences,
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) => ExternalBackupAutoProvider(
            preferences: businessPreferences,
            settings: ctx.read<SettingsProvider>(),
            reminder: ctx.read<BackupReminderProvider>(),
            webdav: ctx.read<BackupProvider>(),
            s3: ctx.read<S3BackupProvider>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) => LocalSnapshotProvider(
            appDataDirectory: appDataDirectory,
            chatService: ctx.read<ChatService>(),
            businessRepository: databaseLease.businessRepository,
            businessPreferences: businessPreferences,
            isBusy: () {
              // Never compete with a reply the user is watching, nor with a
              // backup, restore or import that is already holding the
              // database. Local-file restores also use the process-wide tracker.
              if (ChatActions.hasAnyActiveGeneration) {
                return LocalSnapshotSkipReason.generating;
              }
              if (BackupActivity.isActive ||
                  ctx.read<BackupProvider>().busy ||
                  ctx.read<S3BackupProvider>().busy) {
                return LocalSnapshotSkipReason.busy;
              }
              return null;
            },
          ),
        ),
      ],
      child: Builder(
        builder: (context) {
          final host = Localizations.localeOf(context);
          final supported =
              const NavoAiDelegate().isSupported(host) ||
              AppLocalizations.supportedLocales.any(
                (l) =>
                    l.languageCode == host.languageCode &&
                    l.scriptCode == host.scriptCode,
              );
          return Localizations.override(
            context: context,
            locale: supported ? host : const Locale('en'),
            delegates: const [
              NavoAiDelegate(),
              ...AppLocalizations.localizationsDelegates,
            ],
            child: _ClientHome(
              session: session,
              onReady: onReady,
              homeBuilder: homeBuilder,
            ),
          );
        },
      ),
    );
  }
}

class _ClientHome extends StatefulWidget {
  const _ClientHome({
    required this.session,
    required this.onReady,
    required this.homeBuilder,
  });
  final ClientSession session;
  final Future<void> Function(SettingsProvider) onReady;
  final Widget Function(BuildContext, SettingsProvider, Widget) homeBuilder;
  @override
  State<_ClientHome> createState() => _ClientHomeState();
}

class _ClientHomeState extends State<_ClientHome> {
  late final Future<void> _ready;
  @override
  void initState() {
    super.initState();
    _ready = _configure();
  }

  Future<void> _configure() async {
    final settings = context.read<SettingsProvider>();
    await settings.loaded;
    if (!mounted) return;
    settings.applyGlobalProxyOverridesIfNeeded();
    settings.addListener(settings.applyGlobalProxyOverridesIfNeeded);
    await widget.onReady(settings);
    if (!mounted) return;
    final l = AppLocalizations.of(context)!;
    final assistants = context.read<AssistantProvider>();
    await assistants.loaded;
    if (!mounted) return;
    await assistants.ensureDefaults(context);
    if (!mounted) return;
    context.read<ChatService>().setDefaultConversationTitle(
      l.chatServiceDefaultConversationTitle,
    );
    context.read<UserProvider>().setDefaultNameIfUnset(
      l.userProviderDefaultUserName,
    );
    if (DesktopStartupService.isDesktop && !widget.session.access.fresh) {
      await context.read<HotkeyProvider>().initialize();
      if (!mounted) return;
    }
    _wireWorkspaceServices(context);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    return FutureBuilder<void>(
      future: _ready,
      builder: (context, state) {
        if (state.hasError) {
          return ClientNavigation.of(context)?.failure ??
              Center(
                child: Text(MaterialLocalizations.of(context).alertDialogLabel),
              );
        }
        if (state.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        final host = Theme.of(context);
        final palette = ThemePalettes.byId(ThemePalettes.defaultId);
        final base = host.brightness == Brightness.dark
            ? buildDarkThemeForScheme(palette.dark)
            : buildLightThemeForScheme(palette.light);
        // Resolve effective app font family (system/local alias)
        String? effectiveAppFontFamily() {
          final fam = settings.appFontFamily;
          if (fam == null || fam.isEmpty) return null;
          return fam;
        }

        final effectiveAppFont = effectiveAppFontFamily();

        // Apply user-selected app font to theme text styles and app bar
        ThemeData applyAppFont(ThemeData base) {
          if (effectiveAppFont == null || effectiveAppFont.isEmpty) {
            return base;
          }
          TextStyle? withFamily(TextStyle? s) =>
              s?.copyWith(fontFamily: effectiveAppFont);
          TextTheme apply(TextTheme t) => t.copyWith(
            displayLarge: withFamily(t.displayLarge),
            displayMedium: withFamily(t.displayMedium),
            displaySmall: withFamily(t.displaySmall),
            headlineLarge: withFamily(t.headlineLarge),
            headlineMedium: withFamily(t.headlineMedium),
            headlineSmall: withFamily(t.headlineSmall),
            titleLarge: withFamily(t.titleLarge),
            titleMedium: withFamily(t.titleMedium),
            titleSmall: withFamily(t.titleSmall),
            bodyLarge: withFamily(t.bodyLarge),
            bodyMedium: withFamily(t.bodyMedium),
            bodySmall: withFamily(t.bodySmall),
            labelLarge: withFamily(t.labelLarge),
            labelMedium: withFamily(t.labelMedium),
            labelSmall: withFamily(t.labelSmall),
          );
          final bar = base.appBarTheme;
          final appBar = bar.copyWith(
            titleTextStyle: (bar.titleTextStyle ?? const TextStyle()).copyWith(
              fontFamily: effectiveAppFont,
            ),
            toolbarTextStyle: (bar.toolbarTextStyle ?? const TextStyle())
                .copyWith(fontFamily: effectiveAppFont),
          );
          // Apply as default family to all text in ThemeData
          return base.copyWith(
            textTheme: apply(base.textTheme),
            primaryTextTheme: apply(base.primaryTextTheme),
            appBarTheme: appBar,
          );
        }

        final scopedTheme = applyAppFont(base);
        final merged = scopedTheme.copyWith(
          scaffoldBackgroundColor: host.scaffoldBackgroundColor,
          extensions: [...host.extensions.values, ...base.extensions.values],
          pageTransitionsTheme: host.pageTransitionsTheme,
          iconTheme: host.iconTheme,
          dividerTheme: host.dividerTheme,
          switchTheme: host.switchTheme,
          textSelectionTheme: host.textSelectionTheme,
          progressIndicatorTheme: host.progressIndicatorTheme,
          bottomSheetTheme: host.bottomSheetTheme,
          dialogTheme: host.dialogTheme,
          tooltipTheme: host.tooltipTheme,
          splashFactory: host.splashFactory,
          listTileTheme: host.listTileTheme,
          appBarTheme: effectiveAppFont == null
              ? scopedTheme.appBarTheme.copyWith(
                  titleTextStyle:
                      host.appBarTheme.titleTextStyle ??
                      host.textTheme.titleLarge,
                  toolbarTextStyle:
                      host.appBarTheme.toolbarTextStyle ??
                      host.textTheme.bodyMedium,
                )
              : scopedTheme.appBarTheme,
          textTheme: effectiveAppFont == null
              ? host.textTheme
              : scopedTheme.textTheme,
          primaryTextTheme: effectiveAppFont == null
              ? host.primaryTextTheme
              : scopedTheme.primaryTextTheme,
          colorScheme: host.colorScheme,
        );
        return Theme(
          data: merged,
          child: LocalSnapshotScheduler(
            child: ExternalBackupAutoScheduler(
              child: AppOverlays(
                child: NavigatorPopHandler<Object?>(
                  onPopWithResult: (result) {
                    if (KelivoPane.canPop) unawaited(KelivoPane.pop());
                  },
                  child: Navigator(
                    key: rootNavigatorKey,
                    observers: [routeObserver],
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (context) => widget.homeBuilder(
                        context,
                        context.watch<SettingsProvider>(),
                        DesktopStartupService.isDesktop &&
                                !widget.session.access.fresh
                            ? const DesktopHomePage()
                            : const HomePage(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
