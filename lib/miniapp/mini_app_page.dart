//
//  mini_app_page.dart
//
//  Mini App container with WebView + bridge lifecycle.
//  Presentations: mobile sheet, tablet embedded panel, desktop OS window.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';

import '../chat/link_handler.dart';
import '../components/adaptive_anchored_surface.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/glass_popup_menu.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import '../theme/glass_surface_style.dart';
import 'mini_app_bridge.dart';
import 'mini_app_os_window.dart';
import 'mini_app_theme.dart';
import 'mini_app_viewport.dart';
import 'mini_app_webview.dart';
import 'mini_app_window_host.dart';

/// Desktop / tablet Mini App panel width (Telegram phone chrome).
const double kDesktopMiniAppWidth = 420;

/// Tablet panel max height as a fraction of the window height.
const double kDesktopMiniAppMaxHeightFraction = 0.9;

/// How the Mini App chrome is presented.
enum MiniAppPresentation {
  /// Legacy full-screen scaffold (unused by launcher; kept for tests).
  route,

  /// Centered phone-sized panel (tablet / dialog).
  embedded,

  /// Dedicated desktop OS window.
  window,

  /// Mobile drag-to-dismiss sheet (near full height).
  sheet,
}

enum MiniAppLaunchKind {
  /// openWebApp — has launch_id; close via closeWebApp.
  session,

  /// getWebAppUrl / getWebAppLinkUrl / getMainWebApp — sendData via sendWebAppData.
  urlOnly,
}

class MiniAppLaunchArgs {
  const MiniAppLaunchArgs({
    required this.url,
    required this.botUserId,
    required this.kind,
    this.launchId,
    this.buttonText = '',
    this.title = '',
  });

  final String url;
  final int botUserId;
  final MiniAppLaunchKind kind;
  final int? launchId;
  final String buttonText;
  final String title;
}

class MiniAppPage extends StatefulWidget {
  const MiniAppPage({
    super.key,
    required this.args,
    this.presentation = MiniAppPresentation.route,
    this.embedded = false,
    this.windowClient,
    this.onRequestExpand,
  });

  final MiniAppLaunchArgs args;

  /// Preferred presentation mode.
  final MiniAppPresentation presentation;

  /// Backward-compatible: when true and [presentation] is route, treat as embedded.
  final bool embedded;

  /// IPC client when [presentation] is [MiniAppPresentation.window].
  final MiniAppWindowClient? windowClient;

  /// Optional expand hook for sheet hosts (animate to full height).
  final Future<void> Function()? onRequestExpand;

  MiniAppPresentation get resolvedPresentation {
    if (presentation != MiniAppPresentation.route) return presentation;
    if (embedded) return MiniAppPresentation.embedded;
    return MiniAppPresentation.route;
  }

  @override
  State<MiniAppPage> createState() => _MiniAppPageState();
}

class _MiniAppPageState extends State<MiniAppPage> {
  final _webHandle = MiniAppWebViewHandle();
  final _webViewKey = GlobalKey();
  final _viewportKey = GlobalKey();
  var _loading = true;
  var _closing = false;
  var _sessionClosed = false;
  var _expanded = true;
  var _backVisible = false;
  var _mainVisible = false;
  var _mainText = '';
  var _mainActive = true;
  Color? _mainColor;
  Color? _mainTextColor;
  double _viewportHeight = 0;

  MiniAppPresentation get _mode => widget.resolvedPresentation;
  bool get _isWindow => _mode == MiniAppPresentation.window;
  bool get _isEmbedded => _mode == MiniAppPresentation.embedded;
  bool get _isSheet => _mode == MiniAppPresentation.sheet;

  @override
  void initState() {
    super.initState();
    // Desktop window / tablet panel start non-expanded; sheet starts expanded.
    _expanded = _isSheet || _mode == MiniAppPresentation.route;
  }

  @override
  void dispose() {
    if (!_isWindow && !_sessionClosed) {
      unawaited(_closeSessionLocal());
    }
    super.dispose();
  }

  Future<void> _setExpanded(bool enabled) async {
    if (_isWindow) {
      await miniAppOsWindowSetExpanded(enabled);
    } else if (_isSheet && enabled) {
      await widget.onRequestExpand?.call();
    }
    if (!mounted) return;
    setState(() => _expanded = enabled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_emitViewport());
      unawaited(_emitSafeArea());
    });
  }

  Future<void> _toggleExpanded() async {
    await _setExpanded(!_expanded);
  }

  Future<void> _closeSessionLocal() async {
    if (_sessionClosed) return;
    _sessionClosed = true;
    final launchId = widget.args.launchId;
    if (widget.args.kind != MiniAppLaunchKind.session || launchId == null) {
      return;
    }
    try {
      await TdClient.shared.query({
        '@type': 'closeWebApp',
        'web_app_launch_id': launchId.toString(),
      });
    } catch (_) {}
  }

  Future<void> _pop({bool initFailed = false}) async {
    if (_closing) return;
    _closing = true;

    if (_isWindow) {
      await _webHandle.disposeSession();
      if (mounted) setState(() {});
      await Future.any<void>([
        WidgetsBinding.instance.endOfFrame,
        Future<void>.delayed(const Duration(milliseconds: 120)),
      ]);
      final client = widget.windowClient;
      if (initFailed) {
        await client?.initFailed(widget.args.url);
      } else if (widget.args.kind == MiniAppLaunchKind.session) {
        await client?.closeWebApp(widget.args);
      }
      _sessionClosed = true;
      await miniAppOsWindowClose();
      return;
    }

    await _closeSessionLocal();
    if (mounted) Navigator.of(context).pop(initFailed ? false : true);
  }

  Future<void> _onInitFailed(Object error) async {
    if (kDebugMode) {
      debugPrint('MiniApp WebView init failed: $error');
    }
    await _pop(initFailed: true);
  }

  void _measureViewport() {
    if (!mounted || _closing) return;
    final box = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final h = box.size.height;
    if ((h - _viewportHeight).abs() < 0.5) return;
    _viewportHeight = h;
    unawaited(_emitViewport());
  }

  Future<void> _emitViewport() async {
    if (!mounted) return;
    final height = _viewportHeight > 0
        ? _viewportHeight
        : MediaQuery.sizeOf(context).height;
    await _webHandle.runJavaScript(
      miniAppReceiveEventScript(
        'viewport_changed',
        miniAppViewportPayload(height: height, isExpanded: _expanded),
      ),
    );
  }

  Future<void> _emitTheme() async {
    if (!mounted) return;
    final theme = miniAppThemeParamsJs(context);
    await _webHandle.runJavaScript(
      miniAppReceiveEventScript('theme_changed', {'theme_params': theme}),
    );
  }

  Future<void> _emitSafeArea() async {
    if (!mounted) return;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final chromeTop = _isSheet
        ? 28.0 + 48.0
        : (_isEmbedded || _isWindow || _mode == MiniAppPresentation.route)
        ? 48.0
        : 0.0;
    final chromeBottom = (_mainVisible && _mainText.isNotEmpty)
        ? 48.0 + 12.0
        : 0.0;
    final safe = miniAppSafeAreaInsets(viewPadding);
    final content = miniAppContentSafeAreaInsets(
      viewPadding: viewPadding,
      chromeTop: chromeTop,
      chromeBottom: chromeBottom,
    );
    await _webHandle.runJavaScript(
      miniAppReceiveEventScript('safe_area_changed', safe),
    );
    await _webHandle.runJavaScript(
      miniAppReceiveEventScript('content_safe_area_changed', content),
    );
  }

  Color? _parseWebColor(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    var hex = raw.trim();
    if (hex.startsWith('#')) hex = hex.substring(1);
    if (hex.length == 6) {
      final value = int.tryParse(hex, radix: 16);
      if (value == null) return null;
      return Color(0xFF000000 | value);
    }
    return null;
  }

  Future<void> _onBridgeMessage(String raw) async {
    if (!mounted || _closing) return;
    final parsed = parseMiniAppBridgeMessage(raw);
    if (parsed == null) return;
    await handleMiniAppEvent(
      eventType: parsed.eventType,
      eventData: parsed.eventData,
      onReady: () async {
        await _emitTheme();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _measureViewport();
          unawaited(_emitSafeArea());
        });
      },
      onClose: _pop,
      onExpand: () async {
        if (!_expanded) await _setExpanded(true);
        await _emitViewport();
      },
      onSetupMainButton: (data) async {
        if (!mounted) return;
        setState(() {
          _mainVisible = data['is_visible'] == true;
          _mainActive = data['is_active'] != false;
          _mainText = data['text']?.toString() ?? '';
          _mainColor = _parseWebColor(data['color']);
          _mainTextColor = _parseWebColor(data['text_color']);
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_emitSafeArea());
          _measureViewport();
        });
      },
      onSetupBackButton: (visible) async {
        if (!mounted) return;
        setState(() => _backVisible = visible);
      },
      onRequestTheme: _emitTheme,
      onRequestViewport: _emitViewport,
      onRequestSafeArea: _emitSafeArea,
      onHapticFeedback: () async {
        await HapticFeedback.lightImpact();
      },
      onSendData: (data) async {
        if (widget.args.kind == MiniAppLaunchKind.urlOnly) {
          if (_isWindow) {
            await widget.windowClient?.sendWebAppData(widget.args, data);
          } else {
            try {
              await TdClient.shared.query({
                '@type': 'sendWebAppData',
                'bot_user_id': widget.args.botUserId,
                'button_text': widget.args.buttonText,
                'data': data,
              });
            } catch (_) {}
          }
        }
        await _pop();
      },
      onOpenLink: (url) async {
        if (_isWindow) {
          await widget.windowClient?.openLink(url);
          return;
        }
        if (!mounted) return;
        await openLink(context, url);
      },
      onOpenTelegramLink: (url) async {
        if (_isWindow) {
          await widget.windowClient?.openLink(url);
          return;
        }
        if (!mounted) return;
        await openLink(context, url);
      },
    );
  }

  Future<void> _onMainButtonPressed() async {
    await _webHandle.runJavaScript(
      miniAppReceiveEventScript(
        'main_button_pressed',
        const <String, Object>{},
      ),
    );
  }

  Future<void> _onBackButtonPressed() async {
    await _webHandle.runJavaScript(
      miniAppReceiveEventScript(
        'back_button_pressed',
        const <String, Object>{},
      ),
    );
  }

  String get _title => widget.args.title.isEmpty
      ? AppStrings.t(AppStringKeys.miniAppTitle)
      : widget.args.title;

  void _setLoading(bool loading) {
    if (mounted && !_closing && _loading != loading) {
      setState(() => _loading = loading);
    }
  }

  Future<void> _reload() async {
    _setLoading(true);
    try {
      await _webHandle.reload();
    } on Exception {
      _setLoading(false);
    }
  }

  Widget _buildWebStack() {
    return Column(
      children: [
        Expanded(
          child: KeyedSubtree(
            key: _viewportKey,
            child: LayoutBuilder(
              builder: (context, constraints) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _measureViewport();
                });
                return Stack(
                  children: [
                    Positioned.fill(
                      child: _closing
                          ? const SizedBox.shrink()
                          : MiniAppWebView(
                              key: _webViewKey,
                              url: widget.args.url,
                              handle: _webHandle,
                              onBridgeMessage: (raw) =>
                                  unawaited(_onBridgeMessage(raw)),
                              onHostReady: () {
                                if (_isWindow && !_closing) {
                                  unawaited(
                                    widget.windowClient?.contentReady(),
                                  );
                                }
                              },
                              onPageStarted: (_) => _setLoading(true),
                              onPageFinished: (_) => _setLoading(false),
                              onLoadError: (_) => _setLoading(false),
                              onInitFailed: (error) =>
                                  unawaited(_onInitFailed(error)),
                            ),
                    ),
                    if (_loading)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: context.colors.background,
                              ),
                              child: const MotionCue(
                                initial: true,
                                kind: MotionKind.expand,
                                child: Padding(
                                  padding: EdgeInsets.all(14),
                                  child: NavoBusyIndicator(),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        if (_mainVisible && _mainText.isNotEmpty)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: NavoGlassButton(
                  prominent: true,
                  tint: _mainColor ?? AppTheme.brand,
                  // The shared button validates this server-provided color
                  // against the effective fill and replaces invalid pairs.
                  foregroundColor: _mainTextColor,
                  onPressed: _mainActive
                      ? () => unawaited(_onMainButtonPressed())
                      : null,
                  child: Text(_mainText),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMoreMenu(BuildContext context) {
    final c = context.colors;
    final destructive = Theme.of(context).colorScheme.error;
    final showExpand = _isEmbedded || _isWindow;
    final titleStyle = AppTextStyle.body(
      c.textPrimary,
      weight: AppTextWeight.medium,
    );
    return GlassPopupMenu<void>(
      tooltip: AppStrings.t(AppStringKeys.miniAppMore),
      menuBorderRadius: AppRadius.control,
      itemBorderRadius: AppRadius.button,
      trigger: AppIcon(
        HeroAppIcons.ellipsis,
        size: AppIconSize.lg,
        color: c.textPrimary,
      ),
      items: [
        if (showExpand)
          glass.GlassMenuItem(
            icon: AppIcon(
              _expanded ? HeroAppIcons.collapse : HeroAppIcons.expand,
              size: AppIconSize.md,
              color: c.textSecondary,
            ),
            title: AppStrings.t(
              _expanded
                  ? AppStringKeys.miniAppExitFullscreen
                  : AppStringKeys.miniAppFullscreen,
            ),
            titleStyle: titleStyle,
            onTap: () => unawaited(_toggleExpanded()),
          ),
        glass.GlassMenuItem(
          icon: AppIcon(
            HeroAppIcons.arrowsRotate,
            size: AppIconSize.md,
            color: c.textSecondary,
          ),
          title: AppStrings.t(AppStringKeys.miniAppReload),
          titleStyle: titleStyle,
          onTap: () => unawaited(_reload()),
        ),
        glass.GlassMenuItem(
          icon: AppIcon(
            HeroAppIcons.xmark,
            size: AppIconSize.md,
            color: destructive,
          ),
          title: AppStrings.t(AppStringKeys.miniAppClose),
          titleStyle: AppTextStyle.body(
            destructive,
            weight: AppTextWeight.medium,
          ),
          isDestructive: true,
          onTap: () => unawaited(_pop()),
        ),
      ],
    );
  }

  Widget _buildChromeBar({
    required BuildContext context,
    Widget? leadingExtra,
  }) {
    final c = context.colors;
    return MotionCue(
      initial: true,
      kind: MotionKind.pane,
      child: _chromeSurface(context, c, leadingExtra),
    );
  }

  Widget _chromeSurface(BuildContext context, AppColors c, Widget? leadingExtra) {
    return pageHeaderBar(
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              ?leadingExtra,
              if (_backVisible)
                NavoGlassIconButton(
                  icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                  color: c.textPrimary,
                  onPressed: () => unawaited(_onBackButtonPressed()),
                ),
              const Spacer(),
              _buildMoreMenu(context),
            ],
          ),
        ),
      ),
    );
  }

  BoxConstraints _panelConstraints(Size size) {
    if (_expanded && _isEmbedded) {
      return BoxConstraints.tightFor(
        width: math.min(size.width, 720),
        height: size.height * 0.96,
      );
    }
    final maxH = size.height * kDesktopMiniAppMaxHeightFraction;
    return normalizeViewportConstraints(
      viewport: size,
      maxWidth: kDesktopMiniAppWidth,
      maxHeight: maxH,
      minWidth: kDesktopMiniAppWidth,
      minHeight: math.max(320, maxH * 0.7),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
    );
  }

  Widget _platformViewShell(
    BuildContext context, {
    required Widget child,
    required BorderRadius borderRadius,
    bool showShadow = false,
  }) {
    final c = context.colors;
    final panel = ClipRRect(
      borderRadius: borderRadius,
      child: ColoredBox(
        // A WebView is content, not navigation chrome. Keeping its host opaque
        // avoids a full-window live PlatformView backdrop capture while the
        // toolbar/menu above it retain the actual liquid-glass treatment.
        color: c.panelBackground.withValues(alpha: 0.98),
        child: child,
      ),
    );
    if (!showShadow) return panel;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(
          color: surfaceBorder(context),
          width: AppMetric.divider,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 30,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: panel,
    );
  }

  Widget _buildEmbedded(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final radius = _expanded ? AppRadius.sheet : AppRadius.sheet;
    return EscDismissible(
      onEscape: () => unawaited(_pop()),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: _panelConstraints(size),
          child: _platformViewShell(
            context,
            showShadow: true,
            borderRadius: BorderRadius.circular(radius),
            child: Column(
              children: [
                _buildChromeBar(context: context),
                Expanded(child: _buildWebStack()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWindow(BuildContext context) {
    return EscDismissible(
      onEscape: () {
        if (_expanded) {
          unawaited(_setExpanded(false));
        } else {
          unawaited(_pop());
        }
      },
      child: _platformViewShell(
        context,
        borderRadius: BorderRadius.zero,
        child: Column(
          children: [
            _buildChromeBar(context: context),
            Expanded(child: _buildWebStack()),
          ],
        ),
      ),
    );
  }

  Widget _buildSheet(BuildContext context) {
    final c = context.colors;
    return _platformViewShell(
      context,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: Column(
        children: [
          // Drag-to-dismiss only on the handle — not the WebView.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragEnd: (details) {
              final v = details.primaryVelocity ?? 0;
              if (v > 280) {
                unawaited(_pop());
              }
            },
            child: SizedBox(
              height: 28,
              child: Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.textSecondary.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ),
          _buildChromeBar(
            context: context,
            leadingExtra: NavoGlassIconButton(
              icon: const Icon(Icons.close),
              tooltip: AppStrings.t(AppStringKeys.miniAppClose),
              color: c.textPrimary,
              onPressed: () => unawaited(_pop()),
            ),
          ),
          Expanded(child: _buildWebStack()),
        ],
      ),
    );
  }

  Widget _buildFullscreen(BuildContext context) {
    final c = context.colors;
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      appBar: NavoGlassAppBar(
        height: kToolbarHeight,
        title: Text(
          _title,
          style: AppTextStyle.title(
            c.textPrimary,
            weight: AppTextWeight.medium,
          ),
        ),
        pinnedLeading: [
          glass.GlassBarItem.icon(
            id: _backVisible ? 'miniapp-back' : 'miniapp-close',
            icon: Icon(_backVisible ? Icons.arrow_back_ios_new : Icons.close),
            label: _backVisible
                ? MaterialLocalizations.of(context).backButtonTooltip
                : AppStrings.t(AppStringKeys.countryPickerCancel),
            onTap: () => _backVisible
                ? unawaited(_onBackButtonPressed())
                : unawaited(_pop()),
          ),
        ],
        pinnedActions: [
          if (_backVisible)
            glass.GlassBarItem.icon(
              id: 'miniapp-close',
              icon: const Icon(Icons.close),
              label: AppStrings.t(AppStringKeys.miniAppClose),
              onTap: () => unawaited(_pop()),
            ),
        ],
      ),
      body: _buildWebStack(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (_mode) {
      MiniAppPresentation.embedded => _buildEmbedded(context),
      MiniAppPresentation.window => _buildWindow(context),
      MiniAppPresentation.sheet => _buildSheet(context),
      MiniAppPresentation.route => _buildFullscreen(context),
    };
  }
}
