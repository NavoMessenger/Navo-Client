import 'tdlib/td_presence_reporter.dart';
import 'chat/outgoing_media_files.dart';
import 'dart:async';
import 'dart:ui' as ui;
//
//  main.dart
//
//  NavoApp entry point. Wires the controllers (AuthManager, ThemeController,
//  AccountStore, DrawerController) as providers, applies the selected theme +
//  themeMode, and keys the content on the active account so the whole tree
//  rebuilds for the newly active account. Port of the Swift `NavoApp`.
//

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';
import 'ads/ads_bootstrap.dart';
import 'ai/briefing/briefing_controller.dart';

import 'ai/memory/memory_store.dart';
import 'ai/semantic/semantic_search.dart';
import 'ai/smart_reply/knowledge_base_store.dart';
import 'ai/smart_reply/smart_reply_controller.dart';
import 'app/app_icon_badge.dart';
import 'app/app_review_prompt.dart';
import 'app/app_shutdown.dart';
import 'app/app_detach_policy.dart';
import 'app/app_version.dart';
import 'app/content_view.dart';
import 'app/independent_window_coordinator.dart';
import 'app/memory_budget_controller.dart';
import 'app/navo_router.dart';
import 'app/os_deep_link_controller.dart';
import 'app/performance_watchdog.dart';
import 'app/page_transitions.dart';
import 'app/resource_recovery_coordinator.dart';
import 'app/startup_splash_coordinator.dart';
import 'app/startup_trace.dart';
import 'app/theme_link_controller.dart';
import 'app/transition_coordinator.dart';
import 'app/unread_badge_model.dart';
import 'app/window_chat_wallpaper.dart';
import 'auth/account_store.dart';
import 'broadcast/broadcast_runtime.dart';
import 'auth/auth_manager.dart';
import 'channels/forum_topic_controller.dart';
import 'chat/auto_translate_chat_store.dart';
import 'chat/chat_data_provider.dart';
import 'chat/chat_state_store.dart';
import 'chat/music_player_controller.dart';
import 'chat/text_input_clamp.dart';
import 'chat/video_player_orientation.dart';
import 'chats/chat_list_warmup.dart';
import 'components/app_tooltip_scope.dart';
import 'components/desktop.dart';
import 'components/drawer_controller.dart' as dc;
import 'config/telemetry_config.dart';
import 'desktop/desktop_status_tray.dart';
import 'desktop_aux/desktop_aux_window_bootstrap.dart';
import 'firebase_bootstrap.dart';
import 'gift/local_gift_style_store.dart';
import 'gift/stars_balance.dart';
import 'l10n/app_locale_controller.dart';
import 'l10n/app_localizations.dart';
import 'l10n/telegram_language_controller.dart';
import 'media/media_session_coordinator.dart';
import 'miniapp/mini_app_window_bootstrap.dart';
import 'monetization/monetization_store.dart';
import 'notifications/firebase_push_background.dart';
import 'notifications/notification_controller.dart';
import 'notifications/notification_delivery_preferences.dart';
import 'notifications/push_device_registrar.dart';
import 'notifications/tdlib_runtime_ownership.dart';
import 'plus/plus_legacy_cleanup.dart';
import 'plus/plus_runtime.dart';
import 'premium/accent_colors_store.dart';
import 'premium/premium_status.dart';
import 'premium/profile_accent_colors_store.dart';
import 'read_later/read_later_store.dart';
import 'resource/resource_controller.dart';
import 'settings/app_icon_controller.dart';
import 'settings/app_lock_controller.dart';
import 'settings/app_lock_gate.dart';
import 'settings/auto_download_media_controller.dart';
import 'settings/auto_reaction_controller.dart';
import 'settings/download_coordinator.dart';
import 'settings/download_manager_controller.dart';
import 'settings/keyword_blocker.dart';
import 'settings/proxy_auto_switch.dart';
import 'settings/repeat_controller.dart';
import 'settings/translation_controller.dart';
import 'summary/summary_controller.dart';
import 'tdlib/connection_status.dart';
import 'tdlib/telegram_entity_store.dart';
import 'theme/adaptive_glass.dart';
import 'theme/app_theme.dart';
import 'theme/chat_wallpaper.dart';
import 'theme/navo_motion.dart';
import 'theme/system_appearance.dart';
import 'theme/theme_controller.dart';

Future<void> main(List<String> args) async {
  final binding = NavoWidgetsFlutterBinding.ensureInitialized();
  registerAndroidFirebaseBackgroundHandler();
  // Secondary desktop engines branch before splash / TDLib bootstrap. Aux
  // windows never initialize another account/client singleton.
  if (await tryRunDesktopAuxWindow()) return;
  if (await tryRunMiniAppWindow()) return;
  StartupTrace.shared.start();
  await _applyDesktopWindowConstraints();

  StartupSplashCoordinator.shared.preserve(binding);
  MemoryBudgetController.shared.start();
  ResourceRecoveryCoordinator.shared.start();
  PerformanceWatchdog.shared.start();
  try {
    await _bootstrapAndRunApp();
  } catch (error, stackTrace) {
    StartupTrace.shared.record('bootstrap_error', {
      'error': error.runtimeType.toString(),
    });
    debugPrint('[Navo] bootstrap failed: ${error.runtimeType}');
    debugPrintStack(stackTrace: stackTrace);
    _runBootstrapFailureApp();
  }
}

/// 桌面端最小窗口尺寸：防止窗口被拖窄后掉进移动端布局
/// （usesSplitLayout 需要 侧栏最小宽度 + 详情最小宽度）。子窗口在
/// [tryRunMiniAppWindow] 分支已提前返回，这里只作用于主窗口。
Future<void> _applyDesktopWindowConstraints() async {
  if (!isDesktopPlatform) return;
  const minWidth =
      AppMetric.desktopSidebarMin + AppMetric.desktopSplitMinDetail + 48.0;
  try {
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(minWidth, 560));
  } catch (_) {
    // 插件不可用（个别桌面环境）时静默跳过，不阻塞启动。
  }
}

Future<void> _bootstrapAndRunApp() async {
  GoogleFonts.config.allowRuntimeFetching = true;
  if (_shouldUseFvp()) {
    // One FVP/MDK implementation is used on all supported native platforms.
    // Keep platform hardware decoders first; FFmpeg/dav1d are fallbacks for
    // uncommon Telegram media and broken device drivers.
    fvp.registerWith(
      options: {
        'video.decoders': MediaSessionCoordinator.hardwareDecodersFor(
          defaultTargetPlatform,
        ),
        // Keep native decode/display allocations bounded.  The limits still
        // preserve 4K-class output on desktop and exceed phone/tablet viewport
        // requirements while rejecting pathological media dimensions.
        'maxWidth': switch (defaultTargetPlatform) {
          TargetPlatform.macOS ||
          TargetPlatform.windows ||
          TargetPlatform.linux => 3840,
          _ => 2560,
        },
        'maxHeight': switch (defaultTargetPlatform) {
          TargetPlatform.macOS ||
          TargetPlatform.windows ||
          TargetPlatform.linux => 2160,
          _ => 1440,
        },
        'fitMaxSize': true,
        // FVP owns the timeout so a timed-out prepare can be disposed before a
        // software fallback is created; an outer Future.timeout cannot cancel
        // native MDK work by itself.
        'prepareTimeoutMs': 20000,
        'textureTimeoutMs': 8000,
      },
    );
  }
  // Phone: portrait by default; tablet/desktop keep free rotation.
  // Fullscreen video on phone forces landscape via VideoPlayerOrientation.
  await VideoPlayerOrientation.applyAppDefault();
  final prefs = await SharedPreferences.getInstance();
  unawaited(OutgoingMediaFiles.initialize());
  KeywordBlocker.shared.initialize(prefs);
  MusicPlayerController.shared.initialize(prefs);
  ReadLaterStore.shared.initialize(prefs);
  BroadcastRuntime.shared.startMainOwner();
  DownloadManagerController.shared.initialize();
  unawaited(DownloadCoordinator.shared.initialize());
  // On Apple platforms, do not start analytics until the notification -> ATT
  // sequence has completed. Other platforms retain the non-blocking path.
  unawaited(waitForAppleTrackingAuthorization().then((_) => _initTelemetry()));
  // AdMob (Android/iOS only): UMP consent then MobileAds — also non-blocking.
  unawaited(
    PlusRuntime.shared.initialize().then((_) => initAds()).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      debugPrint('ads: startup failed before ATT/AdMob initialization: $error');
    }),
  );
  // Shader preparation is separate from the per-window frame-based policy.
  // User tint/colour preferences remain independent of effective quality.
  await LiquidGlassWidgets.initialize(
    enablePerformanceMonitor: false,
    warmUpMode: GlassWarmUpMode.never,
  );
  await SystemAppearance.shared.initialize();
  final glassThemeController = ThemeController(prefs);
  unawaited(PlusLegacyCleanup.run(glassThemeController));
  var lastChildTint = glassThemeController.glassTint;
  var lastChildPerformance = glassThemeController.glassPerformanceMode;
  var lastChildAccent = glassThemeController.brandColor;
  Timer? childGlassUpdate;
  glassThemeController.addListener(() {
    if (glassThemeController.glassTint == lastChildTint &&
        glassThemeController.glassPerformanceMode == lastChildPerformance &&
        glassThemeController.brandColor == lastChildAccent)
      return;
    childGlassUpdate ??= Timer(const Duration(milliseconds: 16), () {
      childGlassUpdate = null;
      lastChildTint = glassThemeController.glassTint;
      lastChildPerformance = glassThemeController.glassPerformanceMode;
      lastChildAccent = glassThemeController.brandColor;
      unawaited(
        IndependentWindowCoordinator.instance.updateGlassAppearance(
          lastChildTint,
          performanceMode: lastChildPerformance.name,
        ),
      );
    });
  });
  // The package-owned GlassIconButton/Menu widgets read this root theme rather
  // than our local glassSurface settings. Rebuild the wrapper when the user
  // changes glass preferences so dark-mode controls cannot retain stale glow
  // parameters captured at bootstrap.
  final app = AnimatedBuilder(
    animation: Listenable.merge([
      glassThemeController,
      SystemAppearance.shared,
    ]),
    child: NavoApp(prefs: prefs, themeController: glassThemeController),
    builder: (context, child) {
      final glassStyle = SystemAppearance.shared.resolve(
        glassThemeController.glassStyle,
      );
      return NavoAdaptiveGlass(
        child: child!,
        style: glassStyle,
        mode: glassThemeController.glassPerformanceMode,
        reduceMotion: SystemAppearance.shared.reduceMotion,
      );
    },
  );
  _runAppWithNonFatalGoogleFonts(StartupSplashReleaseGate(child: app));
}

void _runBootstrapFailureApp() {
  final languageCode = ui.PlatformDispatcher.instance.locale.languageCode;
  final message = languageCode == 'zh'
      ? '应用启动失败，请完全退出后重试'
      : 'Navo could not start. Quit the app completely and try again.';
  _runAppWithNonFatalGoogleFonts(
    StartupSplashReleaseGate(
      reason: StartupSplashReleaseReason.bootstrapError,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(message, textAlign: TextAlign.center),
            ),
          ),
        ),
      ),
    ),
  );
}

bool _shouldUseFvp() {
  return !kIsWeb;
}

Future<void> _initTelemetry() async {
  if (!TelemetryConfig.analyticsEnabled) return;
  try {
    await FirebaseBootstrap.ensureInitialized();
    final appVersion = await AppVersion.load();
    await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(true);
    await FirebaseAnalytics.instance.setDefaultEventParameters(
      appVersion.analyticsParameters,
    );
    await FirebaseAnalytics.instance.logAppOpen(
      parameters: appVersion.analyticsParameters,
    );
  } catch (error) {
    debugPrint('telemetry init failed: $error');
  }
}

void _runAppWithNonFatalGoogleFonts(Widget app) {
  final previousFlutterOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (_isGoogleFontLoadFailureText(details.exceptionAsString())) return;
    if (kDebugMode &&
        details.exceptionAsString().contains('Null check operator')) {
      debugPrint('[Navo] ${details.exceptionAsString()}');
      debugPrint('[Navo] ${details.stack}');
    }
    previousFlutterOnError?.call(details);
  };

  final previousPlatformOnError = ui.PlatformDispatcher.instance.onError;
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    if (_isGoogleFontLoadFailureText(error.toString())) return true;
    return previousPlatformOnError?.call(error, stack) ?? false;
  };

  runApp(AppTooltipScope(child: app));
}

bool _isGoogleFontLoadFailureText(String value) {
  final text = value.toLowerCase();
  final isGoogleFonts =
      text.contains('google_fonts') ||
      text.contains('googlefonts') ||
      text.contains('fonts.gstatic.com') ||
      text.contains('fonts.googleapis.com');
  if (!isGoogleFonts) return false;
  return text.contains('failed to load font') ||
      text.contains('unable to load font') ||
      text.contains('handshakeexception') ||
      text.contains('socketexception') ||
      text.contains('clientexception');
}

class NavoApp extends StatefulWidget {
  const NavoApp({super.key, required this.prefs, this.themeController});
  final SharedPreferences prefs;
  final ThemeController? themeController;

  @override
  State<NavoApp> createState() => _NavoAppState();
}

class _NavoAppState extends State<NavoApp> {
  late final AuthManager _auth = AuthManager();
  late final ThemeController _theme =
      widget.themeController ?? ThemeController(widget.prefs);
  late final TranslationController _translation = TranslationController(
    widget.prefs,
  );
  late final SummaryController _summary = SummaryController(widget.prefs);
  late final BriefingController _briefing = BriefingController(widget.prefs);
  late final KnowledgeBaseStore _smartReplyKb = KnowledgeBaseStore(
    widget.prefs,
  );
  late final SmartReplyController _smartReply = SmartReplyController(
    prefs: widget.prefs,
    summary: _summary,
    knowledgeBase: _smartReplyKb,
  );
  late final ChatMemoryStore _chatMemory = ChatMemoryStore(widget.prefs);
  late final AutoTranslateChatStore _autoTranslateChats =
      AutoTranslateChatStore(widget.prefs);
  late final SemanticSearchController _semantic = SemanticSearchController(
    widget.prefs,
  );
  late final AppLocaleController _locale = AppLocaleController(widget.prefs);
  late final TelegramLanguageController _telegramLanguage =
      TelegramLanguageController.shared;
  late final AccountStore _accounts = AccountStore(widget.prefs);
  late final dc.DrawerController _drawer = dc.DrawerController();
  late final ThemeLinkController _themeLinks = ThemeLinkController.shared;
  late final OsDeepLinkController _osDeepLinks = OsDeepLinkController.shared;
  late final AppIconController _appIcons = AppIconController(widget.prefs);
  late final AutoDownloadMediaController _autoDownload =
      AutoDownloadMediaController.shared;
  late final UnreadBadgeModel _unread = UnreadBadgeModel()..start();
  late final TelegramEntityStore _entities = TelegramEntityStore.shared;
  late final ChatStateStore _chatState = ChatStateStore.shared;
  late final ChatDataProvider _chatData = ChatDataProvider(_entities);
  late final AppLifecycleListener _lifecycle;
  AccountRouterSession? _routerSession;
  int? _routerSlot;

  GoRouter _routerFor(int slot) {
    if (_routerSession case final session? when _routerSlot == slot) {
      return session.router;
    }
    final previous = _routerSession;
    if (previous != null) {
      NavoRouter.detach(previous);
      previous.dispose();
    }
    _routerSlot = slot;
    final session = NavoRouter.create(
      accountSlot: slot,
      auth: _auth,
      prefs: widget.prefs,
      observers: _analyticsNavigatorObservers(),
    );
    _routerSession = session;
    return session.router;
  }

  @override
  void initState() {
    super.initState();
    _accounts.addListener(_syncPlusAccounts);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await AppShutdown.shared.prepare();
        return ui.AppExitResponse.exit;
      },
      onDetach: () {
        final shutdown = shouldShutdownRuntimeOnDetach(defaultTargetPlatform);
        StartupTrace.shared.record('app_detached', {
          'runtime_shutdown': shutdown,
        });
        if (shutdown) unawaited(AppShutdown.shared.prepare());
      },
    );
    RepeatController.shared.initialize(widget.prefs);
    AutoReactionController.shared.initialize(widget.prefs);
    ResourceController.shared.initialize(widget.prefs);
    ForumTopicController.shared.initialize(widget.prefs);
    NotificationDeliveryPreferences.shared.initialize(widget.prefs);
    AppLockController.shared.initialize(widget.prefs);
    LocalGiftStyleStore.shared.initialize(widget.prefs);
    _theme.loadSelectedEmojiFontIfAvailable();
    _autoDownload.initialize(widget.prefs);
    unawaited(
      IndependentWindowCoordinator.instance.ensureInitialized().then<void>(
        (_) {},
      ),
    );
    // Reserve database ownership before authentication starts TDLib. During
    // bootstrap the registrar declines work and the durable inbox recovers it.
    TdlibRuntimeOwnership.shared.activate(
      actionHandler: NotificationController.shared.handleLocalQuickAction,
      handler: (payload, id) =>
          PushDeviceRegistrar.shared.processForegroundPush(payload, id),
    );
    TdPresenceReporter.shared.start();
    _auth.start();
    ChatListWarmup.shared.start();
    unawaited(_telegramLanguage.initialize(widget.prefs));
    unawaited(_appIcons.initialize());
    unawaited(
      _accounts.recoverStartupAccount(_auth).whenComplete(_syncPlusAccounts),
    );
    NavoRouter.bindAccountSwitcher((slot) => _accounts.switchTo(slot, _auth));
    // Mark a local-notification inbox item as opened before the registrar can
    // consume it during a notification-driven cold start.
    unawaited(
      NotificationController.shared.start().then((_) {
        return PushDeviceRegistrar.shared.start();
      }),
    );
    _smartReply.start();
    unawaited(ConnectionStatus.shared.ensureStarted());
    unawaited(PremiumStatus.shared.ensureStarted());
    unawaited(AccentColorsStore.shared.ensureStarted());
    unawaited(ProfileAccentColorsStore.shared.ensureStarted());
    MonetizationStore.shared.ensureStarted();
    unawaited(StarsBalance.shared.ensureStarted());
    unawaited(ProxyAutoSwitch.shared.ensureStarted());
    unawaited(
      DesktopStatusTray.shared.start(
        accounts: _accounts,
        auth: _auth,
        theme: _theme,
        unread: _unread,
      ),
    );
    unawaited(AppIconBadge.shared.start(unread: _unread, theme: _theme));
    unawaited(_themeLinks.start());
    unawaited(_osDeepLinks.start());
  }

  void _syncPlusAccounts() {
    if (!_accounts.startupSelectionResolved) return;
    final active = _accounts.activeSummary;
    NotificationController.shared.accountNames = {
      for (final account in _accounts.summaries) account.userId: account.name,
    };
    unawaited(
      PlusRuntime.shared.updateDeviceAccounts({
        for (final account in _accounts.summaries)
          '${account.userId}': account.name,
      }, currentTelegramId: active == null ? null : '${active.userId}'),
    );
  }

  @override
  void dispose() {
    _accounts.removeListener(_syncPlusAccounts);
    final session = _routerSession;
    if (session != null) {
      NavoRouter.detach(session);
      session.dispose();
    }
    ResourceRecoveryCoordinator.shared.dispose();
    ChatListWarmup.shared.dispose();
    _chatData.dispose();
    _lifecycle.dispose();
    super.dispose();
  }

  ThemeData _themeData(Brightness brightness, ThemeController theme) {
    final baseColors = brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final colors = baseColors.withAccent(AppTheme.brand);
    final families = theme.effectiveFontFamilyChain();
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: families.isEmpty ? null : families.first,
      fontFamilyFallback: families.length > 1
          ? families.skip(1).toList()
          : null,
      scaffoldBackgroundColor: colors.background,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: AppTheme.brand,
            brightness: brightness,
          ).copyWith(
            surface: colors.background,
            onSurface: colors.textPrimary,
            onSurfaceVariant: colors.textSecondary,
            surfaceContainerLow: compositeSurfaceColor(
              colors.card,
              colors.background,
            ),
            surfaceContainer: compositeSurfaceColor(
              colors.card,
              colors.background,
            ),
            surfaceContainerHigh: compositeSurfaceColor(
              colors.panelBackground,
              colors.background,
            ),
            outlineVariant: colors.divider,
          ),
      // Explicit builders for every platform — a partial map makes Flutter's
      // duration fallback (Cupertino on macOS) disagree with the visual
      // fallback (Zoom on macOS), which stretches Zoom to 500ms.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: NavoSlidePageTransitionsBuilder(),
          TargetPlatform.fuchsia: NavoSlidePageTransitionsBuilder(),
          // iOS 保留 Cupertino 交互式侧滑；两端都使用整页缓存，避免
          // 玻璃/壁纸在转场期间逐帧重绘与残影。
          TargetPlatform.iOS: NavoCupertinoPageTransitionsBuilder(),
          // Trackpad drag-selection must never enter the Cupertino back-swipe
          // arena on macOS. Keep the visual transition but omit its interactive
          // edge recognizer. iOS retains the native swipe-back gesture above.
          TargetPlatform.macOS: NavoMacOsPageTransitionsBuilder(),
          // Windows/Linux 不用 Zoom：Zoom 的 snapshot/scrim 在全局背景下
          // 产生残影，改回与 Android 一致的纯滑动。
          TargetPlatform.windows: NavoSlidePageTransitionsBuilder(),
          TargetPlatform.linux: NavoSlidePageTransitionsBuilder(),
        },
      ),
      extensions: [colors],
      splashFactory: NoSplash.splashFactory,
      highlightColor: colors.pressed,
      hoverColor: colors.hover,
      focusColor: colors.selectedRow,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colors.linkBlue,
        selectionColor: colors.linkBlue.withValues(alpha: .24),
        selectionHandleColor: colors.linkBlue,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.textPrimary,
        contentTextStyle: AppTextStyle.callout(colors.background),
        actionTextColor: colors.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.panelBackground,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ),
    );
    return base.copyWith(
      textTheme: theme.applyAppTextTheme(base.textTheme),
      primaryTextTheme: theme.applyAppTextTheme(base.primaryTextTheme),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _auth),
        ChangeNotifierProvider.value(value: _theme),
        ChangeNotifierProvider.value(value: _translation),
        ChangeNotifierProvider.value(value: _summary),
        ChangeNotifierProvider.value(value: _briefing),
        ChangeNotifierProvider.value(value: _smartReplyKb),
        ChangeNotifierProvider.value(value: _smartReply),
        ChangeNotifierProvider.value(value: _chatMemory),
        ChangeNotifierProvider.value(value: _autoTranslateChats),
        ChangeNotifierProvider.value(value: _semantic),
        ChangeNotifierProvider.value(value: _locale),
        ChangeNotifierProxyProvider<
          AppLocaleController,
          TelegramLanguageController
        >(
          create: (_) => _telegramLanguage,
          update: (_, locale, telegramLanguage) {
            final controller = telegramLanguage ?? _telegramLanguage;
            unawaited(controller.syncAppLocale(locale.locale));
            return controller;
          },
        ),
        ChangeNotifierProvider.value(value: _accounts),
        ChangeNotifierProvider.value(value: _unread),
        ChangeNotifierProvider<TelegramEntityProvider>.value(value: _entities),
        ChangeNotifierProvider<ChatStateStore>.value(value: _chatState),
        ChangeNotifierProvider<ChatDataProvider>.value(value: _chatData),
        ChangeNotifierProvider.value(value: _themeLinks),
        ChangeNotifierProvider.value(value: _osDeepLinks),
        ChangeNotifierProvider.value(value: _appIcons),
        ChangeNotifierProvider.value(value: _autoDownload),
        ChangeNotifierProvider.value(value: RepeatController.shared),
        ChangeNotifierProvider.value(value: AutoReactionController.shared),
        ChangeNotifierProvider.value(value: ForumTopicController.shared),
        ChangeNotifierProvider.value(value: AppLockController.shared),
        ChangeNotifierProvider.value(value: ReadLaterStore.shared),
        ChangeNotifierProvider.value(value: PremiumStatus.shared),
        ChangeNotifierProvider.value(value: AccentColorsStore.shared),
        ChangeNotifierProvider.value(value: ProfileAccentColorsStore.shared),
        ChangeNotifierProvider.value(value: LocalGiftStyleStore.shared),
        ChangeNotifierProvider.value(value: StarsBalance.shared),
        ChangeNotifierProvider.value(value: MonetizationStore.shared),
        ChangeNotifierProvider<dc.DrawerController>.value(value: _drawer),
      ],
      child:
          Selector2<
            AccountStore,
            AuthManager,
            ({int activeSlot, bool startupReady, bool missingCredentials})
          >(
            selector: (_, accounts, auth) => (
              activeSlot: accounts.activeSlot,
              startupReady: accounts.startupSelectionResolved,
              missingCredentials: auth.step is AuthMissingCredentials,
            ),
            builder: (context, startup, _) =>
                Selector2<ThemeController, AppLocaleController, List<Object?>>(
                  selector: (_, theme, locale) => [
                    locale.locale,
                    theme.themeMode,
                    theme.brandColor,
                    theme.fontScale,
                    theme.interfaceScale,
                    theme.chatWallpaperId,
                    ...theme.effectiveFontFamilyChain(),
                  ],
                  builder: (context, _, child) {
                    final theme = context.read<ThemeController>();
                    final locale = context.read<AppLocaleController>();
                    if (!startup.startupReady && !startup.missingCredentials) {
                      StartupTrace.shared.recordRoute('/splash');
                      return MaterialApp(
                        title: 'Navo',
                        debugShowCheckedModeBanner: false,
                        locale: locale.locale,
                        localeResolutionCallback: (locale, _) => locale == null
                            ? AppLocalizations.fallbackLocale
                            : AppLocalizations.resolve(locale),
                        supportedLocales: AppLocalizations.supportedLocales,
                        localizationsDelegates: const [
                          AppLocalizations.delegate,
                          GlobalMaterialLocalizations.delegate,
                          GlobalCupertinoLocalizations.delegate,
                          GlobalWidgetsLocalizations.delegate,
                        ],
                        theme: _themeData(Brightness.light, theme),
                        darkTheme: _themeData(Brightness.dark, theme),
                        themeMode: theme.themeMode,
                        home: const SplashView(),
                      );
                    }
                    return MaterialApp.router(
                      themeAnimationDuration: MotionLevel.of(
                        context,
                      ).time(80, 170, 220),
                      themeAnimationCurve: Curves.easeOutCubic,
                      // showPerformanceOverlay: true,
                      routerConfig: _routerFor(startup.activeSlot),
                      title: 'Navo',
                      debugShowCheckedModeBanner: false,
                      scrollBehavior: isDesktopPlatform
                          ? const DesktopScrollBehavior()
                          : null,
                      locale: locale.locale,
                      localeResolutionCallback: (locale, _) => locale == null
                          ? AppLocalizations.fallbackLocale
                          : AppLocalizations.resolve(locale),
                      supportedLocales: AppLocalizations.supportedLocales,
                      localizationsDelegates: const [
                        AppLocalizations.delegate,
                        GlobalMaterialLocalizations.delegate,
                        GlobalCupertinoLocalizations.delegate,
                        GlobalWidgetsLocalizations.delegate,
                      ],
                      theme: _themeData(Brightness.light, theme),
                      darkTheme: _themeData(Brightness.dark, theme),
                      themeMode: theme.themeMode,
                      // Apply the user's chosen font size app-wide (设置 › 通用 › 字体大小).
                      builder: (context, child) {
                        final media = withDesktopTitleBarPadding(
                          MediaQuery.of(context),
                        );
                        final currentTheme = Theme.of(context);
                        final themedChild = Theme(
                          data: currentTheme.copyWith(
                            textTheme: theme.applyAppTextTheme(
                              currentTheme.textTheme,
                              boldText: media.boldText,
                            ),
                            primaryTextTheme: theme.applyAppTextTheme(
                              currentTheme.primaryTextTheme,
                              boldText: media.boldText,
                            ),
                          ),
                          child: OsDeepLinkHost(
                            child: ThemeLinkHost(
                              child: child ?? const SizedBox.shrink(),
                            ),
                          ),
                        );
                        final session = _routerSession!;
                        final appChild = Builder(
                          builder: (context) {
                            final split = isSplitChrome(context);
                            return Stack(
                              children: [
                                // The split chat and sidebar share one backdrop
                                // behind the full window, including its insets.
                                Positioned.fill(
                                  child: WindowChatWallpaper(
                                    key: ValueKey(session.generation),
                                    accountSlot: session.accountSlot,
                                    navigation: session.visibleNavigation,
                                    split: split,
                                  ),
                                ),
                                // 整个 Navigator 声明“已铺满壁纸”：所有内嵌页面看到该
                                // 作用域后直接复用全局壁纸。
                                Positioned.fill(
                                  child: EmbeddedWallpaperScope(
                                    showWallpaper: false,
                                    managesConversationWallpaper: split,
                                    child: GlassNavigationShell(
                                      child: themedChild,
                                    ),
                                  ),
                                ),
                                Overlay(
                                  initialEntries: [
                                    OverlayEntry(
                                      builder: (_) =>
                                          const GlobalMusicPlayerOverlay(),
                                    ),
                                  ],
                                ),
                              ],
                            );
                          },
                        );
                        return SystemAppearanceMedia(
                          data: media,
                          child: _ScaledAppView(
                            fontScale: theme.fontScale,
                            interfaceScale: theme.interfaceScale,
                            child: DefaultTextStyle(
                              style: AppTextStyle.body(
                                context.colors.textPrimary,
                              ),
                              child: AppLockGate(child: appChild),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
          ),
    );
  }
}

List<NavigatorObserver> _analyticsNavigatorObservers() {
  final observers = <NavigatorObserver>[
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

class _ScaledAppView extends StatelessWidget {
  const _ScaledAppView({
    required this.fontScale,
    required this.interfaceScale,
    required this.child,
  });

  final double fontScale;
  final double interfaceScale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scale = interfaceScale;
    final virtualSize = Size(
      media.size.width / scale,
      media.size.height / scale,
    );
    final scaledMedia = media.copyWith(
      size: virtualSize,
      padding: _unscaleInsets(media.padding, scale),
      viewPadding: _unscaleInsets(media.viewPadding, scale),
      viewInsets: _unscaleInsets(media.viewInsets, scale),
      systemGestureInsets: _unscaleInsets(media.systemGestureInsets, scale),
      textScaler: TextScaler.linear(fontScale / scale),
    );

    return _KeyboardDismissOnTap(
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: virtualSize.width,
          maxWidth: virtualSize.width,
          minHeight: virtualSize.height,
          maxHeight: virtualSize.height,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: virtualSize.width,
              height: virtualSize.height,
              child: MediaQuery(data: scaledMedia, child: child),
            ),
          ),
        ),
      ),
    );
  }

  EdgeInsets _unscaleInsets(EdgeInsets insets, double scale) {
    return EdgeInsets.fromLTRB(
      insets.left / scale,
      insets.top / scale,
      insets.right / scale,
      insets.bottom / scale,
    );
  }
}

class _KeyboardDismissOnTap extends StatelessWidget {
  const _KeyboardDismissOnTap({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        final focus = FocusManager.instance.primaryFocus;
        if (focus == null || !focus.hasFocus) return;

        // Composer chrome (send / attach / emoji) sits outside the EditableText
        // box. Without this, tapping send unfocuses → soft keyboard collapses
        // then _restoreKeyboardFocus reopens it (visible redraw on mobile).
        if (isSoftKeyboardKeepAliveHit(event.position, viewId: event.viewId)) {
          return;
        }

        final renderObject = focus.context?.findRenderObject();
        if (renderObject is RenderBox && renderObject.attached) {
          final topLeft = renderObject.localToGlobal(Offset.zero);
          final bottomRight = renderObject.localToGlobal(
            Offset(renderObject.size.width, renderObject.size.height),
          );
          final rect = Rect.fromPoints(topLeft, bottomRight);
          if (rect.contains(event.position)) return;
        }

        focus.unfocus();
      },
      child: child,
    );
  }
}
