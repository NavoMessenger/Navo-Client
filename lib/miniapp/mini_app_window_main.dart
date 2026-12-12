//
//  mini_app_window_main.dart
//
//  Entry for a desktop Mini App secondary Flutter engine / OS window.
//

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';
import 'package:navo/l10n/app_localizations.dart';
import '../theme/app_theme.dart';

import '../theme/child_engine_glass.dart';
import '../theme/glass_profile.dart';
import '../theme/glass_performance_controller.dart';
import '../theme/system_appearance.dart';
import 'mini_app_os_window.dart';
import 'mini_app_page.dart';
import 'mini_app_window_host.dart';
import 'mini_app_window_protocol.dart';

/// Boots the Mini App child window (no TDLib init / no window_manager).
Future<void> runMiniAppWindow(WindowController windowController) async {
  final parsed = MiniAppWindowArgs.tryParse(windowController.arguments);
  if (parsed == null || parsed.launch.url.isEmpty) {
    return;
  }

  WidgetsFlutterBinding.ensureInitialized();
  await initializeChildEngineGlass();
  childGlassTint.value = parsed.effectiveGlassTint;
  childGlassPerformance.value = GlassPerformanceMode.decode(
    parsed.glassPerformanceMode,
  );
  applyChildAccent(parsed.brandColor);

  final title = parsed.launch.title.isEmpty
      ? AppStrings.t(AppStringKeys.miniAppTitle)
      : parsed.launch.title;

  // Size/title via navo/miniapp_window (bound to *this* child HWND/NSWindow).
  await miniAppOsWindowConfigure(
    width: kMiniAppWindowWidth,
    height: kMiniAppWindowHeight,
    title: title,
  );
  await windowController.show();

  final locale =
      AppLocalizations.localeFromTag(parsed.localeTag) ??
      AppLocalizations.fallbackLocale;
  Intl.defaultLocale = AppLocalizations.localeKeyFor(
    AppLocalizations.resolve(locale),
  );

  final client = MiniAppWindowClient(windowId: windowController.windowId);
  await windowController.setWindowMethodHandler((call) async {
    if (call.method == 'updateGlassAppearance' && call.arguments is Map) {
      if ((call.arguments as Map).containsKey('brandColor'))
        applyChildAccent((call.arguments as Map)['brandColor']);
      if ((call.arguments as Map).containsKey('glassPerformanceMode')) {
        childGlassPerformance.value = GlassPerformanceMode.decode(
          (call.arguments as Map)['glassPerformanceMode'],
        );
      }
      childGlassTint.value = decodeGlassTint(
        tint: (call.arguments as Map)['glassTint'],
      );
      return null;
    }
    if (call.method == 'updateGlassPreset' && call.arguments is String) {
      childGlassTint.value = decodeGlassTint(preset: call.arguments);
      return null;
    }
    if (call.method == 'closeMiniAppWindow') {
      await miniAppOsWindowClose();
      return null;
    }
    throw MissingPluginException(call.method);
  });
  // Acknowledge only after this child has parsed and applied its launch
  // arguments.  The parent uses this to avoid treating a blank child engine
  // as a successful Mini App launch.
  await client.windowReady();
  final themeMode = switch (parsed.themeMode) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  runApp(
    wrapChildEngineGlass(
      tint: parsed.effectiveGlassTint,
      liveTint: childGlassTint,
      livePerformanceMode: childGlassPerformance,
      windowRole: 'miniApp',
      MiniAppWindowApp(
        args: parsed.launch,
        client: client,
        locale: AppLocalizations.resolve(locale),
        themeMode: themeMode,
      ),
    ),
  );
}

class MiniAppWindowApp extends StatelessWidget {
  const MiniAppWindowApp({
    super.key,
    required this.args,
    required this.client,
    required this.locale,
    required this.themeMode,
  });

  final MiniAppLaunchArgs args;
  final MiniAppWindowClient client;
  final Locale locale;
  final ThemeMode themeMode;

  ThemeData _theme(Brightness brightness) {
    final colors =
        (brightness == Brightness.dark ? AppColors.dark : AppColors.light)
            .withAccent(AppTheme.brand);
    return ThemeData(
      brightness: brightness,
      useMaterial3: true,
      scaffoldBackgroundColor: colors.background,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppTheme.brand,
        brightness: brightness,
      ),
      extensions: [colors],
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: childAccent,
    builder: (context, _, _) => _buildApp(context),
  );

  Widget _buildApp(BuildContext context) {
    return MaterialApp(
      title: args.title.isEmpty
          ? AppStrings.t(AppStringKeys.miniAppTitle)
          : args.title,
      builder: (context, child) =>
          SystemAppearanceMedia(child: child ?? const SizedBox.shrink()),
      debugShowCheckedModeBanner: false,
      locale: locale,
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
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: themeMode,
      home: MiniAppPage(
        args: args,
        presentation: MiniAppPresentation.window,
        windowClient: client,
      ),
    );
  }
}
