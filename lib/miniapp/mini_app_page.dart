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

import 'package:url_launcher/url_launcher.dart';

import '../chat/link_handler.dart';
import '../components/adaptive_anchored_surface.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/glass_popup_menu.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/overlay_frame.dart';
import '../components/toast.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import '../theme/navo_motion.dart';
import 'mini_app_bridge.dart';
import 'mini_app_checkout.dart';
import 'mini_app_operations.dart';
import 'mini_app_os_window.dart';
import 'mini_app_scanner.dart';
import 'mini_app_theme.dart';
import 'mini_app_viewport.dart';
import 'mini_app_webview.dart';
import 'mini_app_webview_host.dart';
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

  bool get canSendData =>
      kind == MiniAppLaunchKind.urlOnly &&
      buttonText.isNotEmpty &&
      botUserId > 0;
  Map<String, dynamic> sendRequest(String data) => {
    '@type': 'sendWebAppData',
    'bot_user_id': botUserId,
    'button_text': buttonText,
    'data': data,
  };
  final String title;
}

class MiniAppPage extends StatefulWidget {
  static void dismissForAccountChange(GlobalKey key) {
    final state = key.currentState;
    if (state is! _MiniAppPageState || state._isWindow) return;
    final dialog = state._dialogRoute;
    if (dialog != null && dialog.isActive) {
      dialog.navigator?.removeRoute(dialog);
    }
    unawaited(state._pop());
  }

  const MiniAppPage({
    super.key,
    required this.args,
    this.presentation = MiniAppPresentation.route,
    this.embedded = false,
    this.windowClient,
    this.onRequestExpand,
    this.sessionFactory,
    this.client,
  });

  final MiniAppLaunchArgs args;
  @visibleForTesting
  final MiniAppWebViewSession Function()? sessionFactory;
  @visibleForTesting
  final TdClient? client;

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
  late final TdClient _client = widget.client ?? TdClient.shared;
  final _webHandle = MiniAppWebViewHandle();
  final _webViewKey = GlobalKey();
  final _viewportKey = GlobalKey();
  var _loading = true;
  var _closing = false;
  var _sessionClosed = false;
  var _expanded = true;
  var _backVisible = false;
  var _main = const <String, dynamic>{}, _secondary = const <String, dynamic>{};
  bool _visible(Map<String, dynamic> data) =>
      data['is_visible'] == true &&
      data['text'] is String &&
      (data['text'] as String).trim().isNotEmpty;
  bool get _stacked =>
      _visible(_main) &&
      _visible(_secondary) &&
      const {'top', 'bottom'}.contains(_secondary['position']);
  bool get _hasButtons => _visible(_main) || _visible(_secondary);
  bool _settings = false,
      _confirmClose = false,
      _dialog = false,
      _sending = false,
      _failed = false;
  Color? _background, _bottom, _header;
  int _document = 0;
  int? _ownerSlot, _ownerClient;
  ModalRoute<dynamic>? _dialogRoute;

  bool get _current =>
      mounted &&
      !_closing &&
      (_isWindow || _client.isClientActiveForSlot(_ownerSlot!, _ownerClient!));
  double _viewportHeight = 0;

  MiniAppPresentation get _mode => widget.resolvedPresentation;
  bool get _isWindow => _mode == MiniAppPresentation.window;
  bool get _isEmbedded => _mode == MiniAppPresentation.embedded;
  bool get _isSheet => _mode == MiniAppPresentation.sheet;

  @override
  void initState() {
    super.initState();
    if (!_isWindow) {
      _ownerSlot = _client.activeSlot;
      _ownerClient = _client.requestClientId;
    }
    // Desktop window / tablet panel start non-expanded; sheet starts expanded.
    _expanded = _isSheet || _mode == MiniAppPresentation.route;
  }

  @override
  void dispose() {
    if (_fullscreen && !_isWindow) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    if (!_isWindow && !_sessionClosed) {
      unawaited(_closeSessionLocal());
    }
    super.dispose();
  }

  Map<String, String>? _lastTheme;
  EdgeInsets? _lastInsets;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = miniAppThemeParamsJs(context);
    final insets = MediaQuery.viewPaddingOf(context);
    final themeChanged = _lastTheme != null && !mapEquals(theme, _lastTheme);
    final insetsChanged = _lastInsets != null && insets != _lastInsets;
    _lastTheme = theme;
    _lastInsets = insets;
    if (themeChanged || insetsChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_current) return;
        if (themeChanged) unawaited(_emitTheme());
        if (insetsChanged) unawaited(_emitSafeArea());
      });
    }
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
      if (_client.clientId(_ownerSlot!) != _ownerClient) return;
      await _client.queryTo(
        {'@type': 'closeWebApp', 'web_app_launch_id': launchId.toString()},
        _ownerClient!,
        timeout: const Duration(seconds: 2),
      );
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

    unawaited(_closeSessionLocal());
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      if (route.isActive) route.navigator?.removeRoute(route);
    } else {
      Navigator.of(context).pop(!initFailed);
    }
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
        miniAppViewportPayload(
          height: height,
          isExpanded: _expanded || _fullscreen,
        ),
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
    final chromeTop = _fullscreen
        ? 48.0
        : _isSheet
        ? 28.0 + 48.0
        : (_isEmbedded || _isWindow || _mode == MiniAppPresentation.route)
        ? 48.0
        : 0.0;
    final chromeBottom = _stacked
        ? 116.0
        : _hasButtons
        ? 60.0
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

  Future<void> _emit(
    String name, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (_current) {
      await _webHandle.runJavaScript(miniAppReceiveEventScript(name, data));
    }
  }

  Future<void> _requestClose() async {
    if (_closing || _dialog) return;
    if (_confirmClose) {
      _dialog = true;
      final doc = _document;
      try {
        final confirmed = await showGlassDialog<bool>(
          context: context,
          title: AppStringKeys.miniAppClose,
          message: AppStringKeys.miniAppConfirmClose,
          actions: (ctx) {
            _dialogRoute = ModalRoute.of(ctx);
            return [
              glassDialogAction(
                label: AppStrings.t(AppStringKeys.countryPickerCancel),
                onTap: () => Navigator.of(ctx).pop(false),
              ),
              glassDialogAction(
                label: AppStrings.t(AppStringKeys.miniAppClose),
                destructive: true,
                onTap: () => Navigator.of(ctx).pop(true),
              ),
            ];
          },
        );
        if (!mounted || doc != _document || confirmed != true) return;
      } finally {
        _dialogRoute = null;
        _dialog = false;
      }
    }
    await _pop();
  }

  Future<void> _popup(Map<String, dynamic> data) async {
    if (_dialog) return;
    final popup = parseMiniAppPopup(data);
    if (popup == null) {
      await _emit('popup_closed');
      return;
    }
    final doc = _document;
    _dialog = true;
    String? selected;
    try {
      selected = await showGlassDialog<String>(
        context: context,
        dismissible: true,
        title: popup.title.isEmpty ? _title : popup.title,
        content: Text(popup.message),
        actions: (ctx) {
          _dialogRoute = ModalRoute.of(ctx);
          return [
            for (final button in popup.buttons)
              glassDialogAction(
                label: switch (button.type) {
                  'ok' => AppStrings.t(AppStringKeys.confirmOk),
                  'close' => AppStrings.t(AppStringKeys.miniAppClose),
                  'cancel' => AppStrings.t(AppStringKeys.countryPickerCancel),
                  _ => button.text,
                },
                destructive: button.type == 'destructive',
                onTap: () => Navigator.of(ctx).pop(button.id),
              ),
          ];
        },
      );
    } finally {
      _dialogRoute = null;
      _dialog = false;
      if (doc == _document) {
        await _emit('popup_closed', {'button_id': ?selected});
      }
    }
  }

  Future<void> _buttons(
    Map<String, dynamic> data, {
    bool secondary = false,
  }) async {
    setState(() {
      if (secondary) {
        _secondary = data;
      } else {
        _main = data;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureViewport();
      unawaited(_emitSafeArea());
    });
  }

  Future<void> _send(String data) async {
    if (!_current || _dialog || _sending || !widget.args.canSendData) return;
    _sending = true;
    try {
      if (_isWindow) {
        if (await widget.windowClient?.sendWebAppData(data) != true) {
          throw StateError('Send failed');
        }
      } else {
        await _client.queryTo(
          widget.args.sendRequest(data),
          _ownerClient!,
          timeout: const Duration(seconds: 10),
        );
      }
    } catch (_) {
      _sending = false;
      if (mounted && _current) {
        showToast(context, AppStringKeys.miniAppSendFailed);
      }
      return;
    }
    if (_current) await _pop();
  }

  Future<void> _syncPage() async {
    if (!_current) return;
    _measureViewport();
    await _emitTheme();
    await _emitViewport();
    await _emitSafeArea();
  }

  late final _operations = MiniAppOperations(
    _client,
    _ownerClient!,
    widget.args.botUserId,
    () => _current,
  );
  Future<Map<String, dynamic>> _call(String action, Map<String, dynamic> data) {
    if (!_current) throw StateError('Inactive page');
    return _isWindow
        ? widget.windowClient!.operation(action, data)
        : _operations.call(action, data);
  }

  bool _fullscreen = false, _changingMode = false;
  Route<void>? _scanner;
  Future<void> _modeChange(bool enter) async {
    if (_changingMode || enter && _fullscreen) {
      await _emit('fullscreen_failed', {'error': 'ALREADY_FULLSCREEN'});
      return;
    }
    _changingMode = true;
    try {
      if (enter != _fullscreen) {
        if (_isWindow) {
          await miniAppOsFullscreen(enter);
        } else {
          await SystemChrome.setEnabledSystemUIMode(
            enter ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
          );
        }
        if (!_current) {
          if (enter && !_isWindow) {
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
          }
          return;
        }
        setState(() => _fullscreen = enter);
        await WidgetsBinding.instance.endOfFrame;
      }
      await _emit('fullscreen_changed', {
        'is_fullscreen': enter,
        'blur_enabled': false,
      });
      if (_current) await _syncPage();
    } catch (_) {
      await _emit('fullscreen_failed', {'error': 'UNSUPPORTED'});
    } finally {
      _changingMode = false;
    }
  }

  Widget _immersive() {
    return EscDismissible(
      onEscape: () => unawaited(_modeChange(false)),
      child: Material(
        color: _background ?? opaqueSurfaceColor(context),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildWebStack(),
            Positioned(
              top: 0,
              right: 8,
              child: SafeArea(
                child: NavoGlassIconButton.media(
                  icon: const Icon(Icons.fullscreen_exit),
                  tooltip: AppStrings.t(AppStringKeys.miniAppExitFullscreen),
                  onPressed: () => unawaited(_modeChange(false)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<bool> _consent(String title, String message, String accept) async {
    final result = await showGlassDialog<bool>(
      context: context,
      title: title,
      content: Text(message),
      actions: (ctx) {
        _dialogRoute = ModalRoute.of(ctx);
        return [
          glassDialogAction(
            label: AppStrings.t(AppStringKeys.countryPickerCancel),
            onTap: () => Navigator.pop(ctx, false),
          ),
          glassDialogAction(
            label: accept,
            onTap: () => Navigator.pop(ctx, true),
          ),
        ];
      },
    );
    return result == true;
  }

  Future<void> _operation(String event, Map<String, dynamic> data) async {
    final doc = _document;
    bool current() => _current && doc == _document;
    if (event == 'web_app_invoke_custom_method') {
      final id = data['req_id'];
      if (id is! String) return;
      Map<String, dynamic> response;
      try {
        response = await _call('custom', {
          'method': data['method'],
          'params': data['params'] ?? {},
        });
      } catch (_) {
        response = {'error': 'REQUEST_FAILED'};
      }
      if (current()) {
        await _emit('custom_method_invoked', {'req_id': id, ...response});
      }
      return;
    }
    if (event == 'web_app_close_scan_qr_popup') {
      final scanner = _scanner;
      if (scanner != null && scanner.isActive) {
        scanner.navigator?.removeRoute(scanner);
      }
      return;
    }
    if (event == 'web_app_request_fullscreen' ||
        event == 'web_app_exit_fullscreen') {
      await _modeChange(event == 'web_app_request_fullscreen');
      return;
    }
    final scan = event == 'web_app_open_scan_qr_popup';
    final invoice = event == 'web_app_open_invoice';
    final phone = event == 'web_app_request_phone';
    final slug = data['slug'];
    if (invoice && slug is! String) return;
    final response = scan
        ? 'scan_qr_popup_closed'
        : invoice
        ? 'invoice_closed'
        : phone
        ? 'phone_requested'
        : 'write_access_requested';
    var status = 'cancelled';
    Future<void> complete() => _emit(response, {
      if (invoice) 'slug': slug,
      if (!scan) 'status': status,
    });
    if (_dialog || _sending || ModalRoute.isCurrentOf(context) != true) {
      if (!scan || _scanner == null) await complete();
      return;
    }
    _dialog = true;
    try {
      if (scan) {
        final text = data['text'];
        await showOwnedFullscreenDialog<void>(
          context: context,
          onRoute: (route) {
            _scanner = route;
            _dialogRoute = route;
          },
          builder: (_) => MiniAppScanner(
            prompt: text is String && text.length <= 64 ? text : '',
            onCode: (value) {
              if (current() && _scanner?.isCurrent == true) {
                unawaited(_emit('qr_text_received', {'data': value}));
              }
            },
          ),
        );
      } else if (invoice) {
        status = 'failed';
        if (!RegExp(r'^[a-zA-Z0-9_-]{1,256}$').hasMatch(slug as String)) return;
        final form = await _call('invoice', {
          'slug': slug,
          'theme': miniAppThemeParameters(context),
        });
        if (!current() || !mounted || ModalRoute.isCurrentOf(context) != true) {
          return;
        }
        miniAppPrice(form['type'] as Map<String, dynamic>);
        status =
            await showOwnedFullscreenDialog<String>(
              context: context,
              onRoute: (route) => _dialogRoute = route,
              builder: (_) => MiniAppCheckout(
                form: form,
                slug: slug,
                call: (action, args) {
                  if (!current()) throw StateError('Stale invoice');
                  return _call(action, args);
                },
                external: (url) async {
                  if (!current() || paymentUrl(url) == null) return false;
                  if (_isWindow) return widget.windowClient!.checkoutLink(url);
                  return launchUrl(
                    Uri.parse(url),
                    mode: LaunchMode.externalApplication,
                  );
                },
              ),
            ) ??
            'cancelled';
      } else {
        final info = await _call(phone ? 'checkPhone' : 'checkWrite', {});
        if (!current() || !mounted || ModalRoute.isCurrentOf(context) != true) {
          return;
        }
        if (!phone && info['allowed'] == true) {
          status = 'allowed';
          return;
        }
        final unblock = phone && info['blocked'] == true;
        final title = phone
            ? AppStringKeys.addContactSharePhone
            : AppStringKeys.miniAppWriteAccessTitle;
        final label = AppStrings.t(
          phone
              ? AppStringKeys.chatActionBarSharePhone
              : AppStringKeys.miniAppAllowConfirm,
        );
        final confirmed = await _consent(
          title,
          [
            info['bot'] as String,
            if (!phone) AppStrings.t(AppStringKeys.miniAppWriteAccessMessage),
          ].join('\n\n'),
          unblock
              ? '${AppStrings.t(AppStringKeys.chatUnblockUser)} + $label'
              : label,
        );
        if (!confirmed || !current()) return;
        if (phone) {
          final result = await _call('sendPhone', {'unblock': unblock});
          if (result['sent'] == true) status = 'sent';
        } else {
          await _call('allowWrite', {});
          status = 'allowed';
        }
      }
    } catch (_) {
      if (invoice) status = 'failed';
    } finally {
      _scanner = null;
      _dialogRoute = null;
      _dialog = false;
      if (current()) await complete();
    }
  }

  Future<void> _onBridgeMessage(String raw) async {
    if (!_current) return;
    final parsed = parseMiniAppBridgeMessage(raw);
    if (parsed == null) return;
    // While native UI owns the foreground, the background page must not
    // navigate away from a confirmation, checkout or camera preview.
    if (_dialog &&
        const {
          'web_app_open_link',
          'web_app_open_tg_link',
          'web_app_expand',
          'web_app_request_fullscreen',
          'web_app_exit_fullscreen',
        }.contains(parsed.eventType)) {
      return;
    }
    await handleMiniAppEvent(
      eventType: parsed.eventType,
      eventData: parsed.eventData,
      onReady: _syncPage,
      onOperation: _operation,
      onClose: () async {
        if (!_dialog && !_sending) await _pop();
      },
      onExpand: () async {
        if (!_expanded) await _setExpanded(true);
        await _emitViewport();
      },
      onSetupMainButton: _buttons,
      onSecondaryButton: (data) => _buttons(data, secondary: true),
      onSetupSettingsButton: (visible) async =>
          setState(() => _settings = visible),
      onClosingBehavior: (value) async => setState(() => _confirmClose = value),
      onPopup: _popup,
      onResponse: _emit,
      onColor: (event, data) async {
        final color =
            _parseWebColor(data['color']) ??
            _parseWebColor(miniAppThemeParamsJs(context)[data['color_key']]);
        setState(() {
          switch (event) {
            case 'web_app_set_background_color':
              _background = color;
            case 'web_app_set_bottom_bar_color':
              _bottom = color;
            case 'web_app_set_header_color':
              _header = color;
          }
        });
      },
      onSetupBackButton: (visible) async {
        if (!mounted) return;
        setState(() => _backVisible = visible);
      },
      onRequestTheme: _emitTheme,
      onRequestViewport: _emitViewport,
      onRequestSafeArea: _emitSafeArea,
      onHapticFeedback: (data) async {
        await switch (data['type']) {
          'selection_change' => HapticFeedback.selectionClick(),
          'notification' => HapticFeedback.vibrate(),
          _ => switch (data['impact_style']) {
            'heavy' || 'rigid' => HapticFeedback.heavyImpact(),
            'medium' => HapticFeedback.mediumImpact(),
            _ => HapticFeedback.lightImpact(),
          },
        };
      },
      onSendData: _send,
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

  Future<void> _onBackButtonPressed() => _emit('back_button_pressed');

  Widget _actionButton(Map<String, dynamic> data, bool primary) {
    final progress = data['is_progress_visible'] == true;
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: NavoGlassButton(
        prominent: true,
        tint:
            _parseWebColor(data['color']) ??
            (primary ? null : context.colors.card),
        foregroundColor: _parseWebColor(data['text_color']),
        onPressed: data['is_active'] == false
            ? null
            : () => unawaited(
                _emit(
                  primary ? 'main_button_pressed' : 'secondary_button_pressed',
                ),
              ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                data['text'] as String,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (progress) ...[
              const SizedBox(width: 8),
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actionBar() {
    final first = const {'right', 'bottom'}.contains(_secondary['position']);
    final buttons = [
      if (!first && _visible(_secondary)) _actionButton(_secondary, false),
      if (_visible(_main)) _actionButton(_main, true),
      if (first && _visible(_secondary)) _actionButton(_secondary, false),
    ];
    return ColoredBox(
      color: _bottom ?? Colors.transparent,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: buttons.length == 1
              ? buttons.single
              : _stacked
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: buttons,
                )
              : Row(
                  spacing: 8,
                  children: [
                    for (final button in buttons) Expanded(child: button),
                  ],
                ),
        ),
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
                    if (_background != null)
                      Positioned.fill(child: ColoredBox(color: _background!)),
                    Positioned.fill(
                      child: _closing
                          ? const SizedBox.shrink()
                          : MiniAppWebView(
                              key: _webViewKey,
                              sessionFactory: widget.sessionFactory,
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
                              onPageStarted: (_) {
                                if (!mounted || _closing) return;
                                setState(() {
                                  _document++;
                                  final dialog = _dialogRoute;
                                  if (dialog != null && dialog.isActive) {
                                    dialog.navigator?.removeRoute(dialog);
                                  }
                                  _failed = false;
                                  _loading = true;
                                  _main = _secondary = const {};
                                  _backVisible = _settings = _confirmClose =
                                      false;
                                  _background = _bottom = _header = null;
                                });
                              },
                              onPageFinished: (_) {
                                _setLoading(false);
                                unawaited(_syncPage());
                              },
                              onLoadError: (_) {
                                if (mounted && !_closing) {
                                  setState(() {
                                    _loading = false;
                                    _failed = true;
                                  });
                                }
                              },
                              onInitFailed: (error) =>
                                  unawaited(_onInitFailed(error)),
                            ),
                    ),
                    if (_failed && !_loading)
                      Positioned.fill(
                        child: ColoredBox(
                          color: context.colors.background,
                          child: Center(
                            child: TextButton.icon(
                              onPressed: _reload,
                              icon: const Icon(NavoGlyph.arrowsRotate),
                              label: Text(
                                AppStrings.t(AppStringKeys.miniAppReload),
                              ),
                            ),
                          ),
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
        if (_hasButtons) _actionBar(),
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
      trigger: AppIcon(
        HeroAppIcons.ellipsis,
        size: AppIconSize.lg,
        color: c.textPrimary,
      ),
      items: [
        if (_settings)
          glass.GlassMenuItem(
            icon: AppIcon(
              HeroAppIcons.gear,
              size: AppIconSize.md,
              color: c.textSecondary,
            ),
            title: AppStrings.t(AppStringKeys.profileSettings),
            titleStyle: titleStyle,
            onTap: () => unawaited(_emit('settings_button_pressed')),
          ),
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
          onTap: () => unawaited(_requestClose()),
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

  Widget _chromeSurface(
    BuildContext context,
    AppColors c,
    Widget? leadingExtra,
  ) {
    return pageHeaderBar(
      child: ColoredBox(
        color: _header ?? Colors.transparent,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                ?leadingExtra,
                if (_backVisible)
                  NavoGlassIconButton(
                    icon: Icon(NavoGlyph.back(context), size: 18),
                    color: c.textPrimary,
                    onPressed: () => unawaited(_onBackButtonPressed()),
                  ),
                const Spacer(),
                _buildMoreMenu(context),
              ],
            ),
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
      onEscape: () => unawaited(_requestClose()),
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
          unawaited(_requestClose());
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
                unawaited(_requestClose());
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
              icon: const Icon(NavoGlyph.xmark),
              tooltip: AppStrings.t(AppStringKeys.miniAppClose),
              color: c.textPrimary,
              onPressed: () => unawaited(_requestClose()),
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
      backgroundColor: _header ?? opaqueSurfaceColor(context),
      appBar: NavoGlassAppBar(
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
            icon: Icon(
              _backVisible ? NavoGlyph.back(context) : NavoGlyph.xmark,
            ),
            label: _backVisible
                ? MaterialLocalizations.of(context).backButtonTooltip
                : AppStrings.t(AppStringKeys.countryPickerCancel),
            onTap: () => _backVisible
                ? unawaited(_onBackButtonPressed())
                : unawaited(_requestClose()),
          ),
        ],
        pinnedActions: [
          glass.GlassBarItem.custom(
            id: 'miniapp-more',
            child: Material(
              type: MaterialType.transparency,
              child: _buildMoreMenu(context),
            ),
          ),
          if (_backVisible)
            glass.GlassBarItem.icon(
              id: 'miniapp-close',
              icon: const Icon(NavoGlyph.xmark),
              label: AppStrings.t(AppStringKeys.miniAppClose),
              onTap: () => unawaited(_requestClose()),
            ),
        ],
      ),
      body: ColoredBox(
        color: _background ?? opaqueSurfaceColor(context),
        child: _buildWebStack(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: !_fullscreen && !_backVisible && !_confirmClose,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _closing) return;
        if (result == false) {
          unawaited(_pop());
          return;
        }
        if (_fullscreen) {
          unawaited(_modeChange(false));
        } else if (_backVisible) {
          unawaited(_onBackButtonPressed());
        } else {
          unawaited(_requestClose());
        }
      },
      child: _fullscreen
          ? _immersive()
          : switch (_mode) {
              MiniAppPresentation.embedded => _buildEmbedded(context),
              MiniAppPresentation.window => _buildWindow(context),
              MiniAppPresentation.sheet => _buildSheet(context),
              MiniAppPresentation.route => _buildFullscreen(context),
            },
    );
  }
}
