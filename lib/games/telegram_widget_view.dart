import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/link_handler.dart';
import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../components/viewport_visibility.dart';
import '../platform/widget_storage.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'telegram_widget_windows.dart';

/// Native renderer output comes from Telegram's strict QuickJS sandbox. Bot
/// HTML is never loaded as a page in the privileged Mini App WebView.
class TelegramWidgetView extends StatefulWidget {
  const TelegramWidgetView({
    super.key,
    required this.media,
    required this.chatId,
    required this.messageId,
    required this.maxWidth,
    required this.active,
    required this.chatType,
    required this.outgoing,
  });
  final MessageHtmlWidget media;
  final int chatId, messageId;
  final double maxWidth;
  final bool active, outgoing;
  final String chatType;

  @override
  State<TelegramWidgetView> createState() => _TelegramWidgetViewState();
}

class _TelegramWidgetViewState extends State<TelegramWidgetView>
    with WidgetsBindingObserver {
  late final TdClient _client;
  late final int _slot, _clientId, _generation;
  Future<Map<String, dynamic>>? _me;
  MethodChannel? _channel;
  WidgetHostCommand? _windowsCommand;
  Future<void> _invoke(String method, Object? args) async {
    try {
      if (Platform.isWindows) {
        await _windowsCommand?.call(method, args);
      } else {
        await _channel?.invokeMethod<void>(method, args);
      }
    } on MissingPluginException {
      // A recycled platform view may finish detaching after this update.
    } on PlatformException {
      // A destroyed host cannot receive late lifecycle/data updates.
    }
  }

  Timer? _poll;
  bool _watch = false, _visible = false, _foreground = true, _polling = false;
  late double _height = widget.media.height > 0
      ? widget.media.height.clamp(50, 600).toDouble()
      : 180;
  String? _publicData;
  Map<String, Object?>? _lastTheme;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lastTheme != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_current) return;
        // Updating presentation must not recreate the game's runtime or score.
        final theme = _themeParams(context);
        if (jsonEncode(theme) != jsonEncode(_lastTheme)) {
          _lastTheme = theme;
          unawaited(_invoke('theme', theme));
        }
      });
    }
  }

  bool get _current =>
      mounted &&
      _generation == _client.recoveryGeneration &&
      _client.isClientActiveForSlot(_slot, _clientId);
  bool get _active => _current && _visible && _foreground && widget.active;

  @override
  void initState() {
    super.initState();
    _client = TdClient.shared;
    _slot = _client.activeSlot;
    _clientId = _client.requestClientId;
    _generation = _client.recoveryGeneration;
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    unawaited(_invoke('visible', _active));
    if (!_active) {
      _poll?.cancel();
      _poll = null;
    } else {
      _schedulePoll();
    }
  }

  @override
  void didUpdateWidget(TelegramWidgetView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.publicData != widget.media.publicData) {
      _publicData = null;
    }
    unawaited(_sendData());
    unawaited(_invoke('visible', _active));
  }

  Future<void> _sendData() async => _invoke('data', {
    'chatData': widget.media.chatData,
    'publicData': _publicData ?? widget.media.publicData,
  });
  void _schedulePoll([int seconds = 1]) {
    if (!_active ||
        !_watch ||
        widget.media.widgetId == 0 ||
        _polling ||
        _poll != null) {
      return;
    }
    _poll = Timer(Duration(seconds: math.max(1, seconds)), () async {
      _poll = null;
      if (!_active || !_watch) return;
      _polling = true;
      var period = 10;
      try {
        final result = await _client.queryTo({
          '@type': 'getWidgetPublicData',
          'chat_id': widget.chatId,
          'message_id': widget.messageId,
        }, _clientId);
        if (!_active) return;
        period = result.integer('poll_period') ?? 10;
        _publicData = result.str('data');
        await _sendData();
      } catch (_) {
      } finally {
        _polling = false;
        _schedulePoll(period);
      }
    });
  }

  Future<Object?> _event(MethodCall call) async {
    if (!_current) throw PlatformException(code: 'unavailable');
    final args = call.arguments;
    switch (call.method) {
      case 'change':
        final values = args as Map;
        final height = (values['height'] as num?)?.toDouble();
        if (widget.media.height == 0 &&
            height != null &&
            height.isFinite &&
            height > 0) {
          final next = height.clamp(50, 600).toDouble();
          if ((_height - next).abs() > 0.5) setState(() => _height = next);
        }
        if (values.containsKey('watch')) _watch = values['watch'] == true;
        if (!_watch) {
          _poll?.cancel();
          _poll = null;
        } else {
          _schedulePoll();
        }
      case 'watch':
        _watch = args == true;
        if (_watch) {
          _schedulePoll();
        } else {
          _poll?.cancel();
          _poll = null;
        }
      case 'request':
        if (!_active || !widget.media.canQuery) {
          throw PlatformException(code: 'unavailable');
        }
        final data = (args as Map)['data'] as String? ?? '';
        final result = await _client.queryTo({
          '@type': 'getWidgetQueryAnswer',
          'chat_id': widget.chatId,
          'message_id': widget.messageId,
          'query_type': {'@type': 'widgetQueryTypeData', 'with_wallet': false},
          'data': base64Encode(utf8.encode(data)),
        }, _clientId);
        if (!_current) throw PlatformException(code: 'unavailable');
        final answer = result.str('data');
        return {'result': answer?.isNotEmpty == true ? answer : null};
      case 'openTelegramLink':
        if (_active && args is String) await openLink(context, args);
      case 'openLink':
        if (_active &&
            args is String &&
            await confirmDialog(
              context,
              title: AppStringKeys.miniAppOpen,
              message: args,
            )) {
          if (mounted && _current) await openLink(context, args);
        }
      case 'copyText':
        if (_active && args is String) {
          await Clipboard.setData(ClipboardData(text: args));
          if (mounted && _current) {
            showToast(context, AppStringKeys.topicPostContentCopied);
          }
        }
      case 'haptic':
        if (_active) await HapticFeedback.selectionClick();
    }
    return null;
  }

  Map<String, Object?> _params(
    BuildContext context,
    Map<String, dynamic> me,
    double width,
  ) {
    WidgetStorageControl.registerOwner(_clientId, me.int64('id') ?? 0);
    return {
      'html': widget.media.html,
      'width': width,
      'storageKey': '${me.int64('id')}/${widget.chatId}/${widget.messageId}',
      'isCopy': widget.media.isCopy,
      'canQuery': widget.media.canQuery,
      'backgroundQuery': widget.media.backgroundQuery,
      'chatType': widget.chatType,
      'viewer': {
        'id': me.int64('id'),
        'firstName': me.str('first_name'),
        'lastName': me.str('last_name'),
        'isPremium': me.boolean('is_premium') ?? false,
      },
      'chatData': widget.media.chatData,
      'publicData': _publicData ?? widget.media.publicData,
      'locale': Localizations.localeOf(context).toLanguageTag(),
      ..._themeParams(context),
      'failedLabel': AppStrings.t(AppStringKeys.gameOpenFailed),
      'unsupportedLabel': AppStrings.t(AppStringKeys.gameRequiresIOS16),
    };
  }

  Map<String, Object?> _themeParams(BuildContext context) {
    final c = context.colors;
    String hex(Color color) =>
        '#${color.toARGB32().toRadixString(16).substring(2)}';
    return {
      'colorScheme': Theme.of(context).brightness == Brightness.dark
          ? 'dark'
          : 'light',
      'fontSize': 16.0 * MediaQuery.textScalerOf(context).scale(1),
      'theme': {
        'bg_color': hex(
          widget.outgoing ? c.outgoingBubble.fill : c.bubbleIncoming,
        ),
        'text_color': hex(
          widget.outgoing ? c.outgoingBubble.primary : c.textPrimary,
        ),
        'hint_color': hex(c.textSecondary),
        'link_color': hex(c.linkBlue),
        'button_color': hex(c.linkBlue),
        'button_text_color': '#ffffff',
        'secondary_bg_color': hex(c.searchFill),
        'accent_text_color': hex(c.linkBlue),
        'subtitle_text_color': hex(c.textSecondary),
        'destructive_text_color': '#e53935',
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final width = widget.media.width <= 0
        ? widget.maxWidth
        : widget.media.width
              .toDouble()
              .clamp(math.min(200.0, widget.maxWidth), widget.maxWidth)
              .toDouble();
    if (!(Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS ||
        Platform.isWindows)) {
      return Text(AppStrings.t(AppStringKeys.gameOpenFailed));
    }
    return ViewportVisibility(
      onVisibilityChanged: (visible) {
        _visible = visible;
        if (!visible) {
          _poll?.cancel();
          _poll = null;
          _channel?.setMethodCallHandler(null);
          _channel = null;
          _windowsCommand = null;
          _watch = false;
        }
      },
      builder: (context, visible) {
        _visible = visible;
        if (!visible || !widget.active) {
          return SizedBox(width: width, height: _height);
        }
        _me ??= _client.queryTo({'@type': 'getMe'}, _clientId);
        return SizedBox(
          width: width,
          height: _height,
          child: FutureBuilder(
            future: _me,
            builder: (context, snapshot) {
              final me = snapshot.data;
              if (me == null || !_current) return const SizedBox.shrink();
              final params = _params(context, me, width);
              _lastTheme ??= {
                for (final key in ['theme', 'colorScheme', 'fontSize'])
                  key: params[key],
              };
              void created(int id) {
                _channel = MethodChannel('navo/telegram_widget/$id')
                  ..setMethodCallHandler(_event);
                _schedulePoll();
              }

              final key = ValueKey((widget.media.html, width));
              return ClipRect(
                child: Platform.isWindows
                    ? TelegramWidgetWindows(
                        key: key,
                        params: params,
                        onEvent: _event,
                        onCreated: (command) {
                          _windowsCommand = command;
                          unawaited(_invoke('visible', _active));
                          _schedulePoll();
                        },
                      )
                    : Platform.isIOS
                    ? UiKitView(
                        key: key,
                        viewType: 'navo/telegram_widget',
                        creationParams: params,
                        creationParamsCodec: const StandardMessageCodec(),
                        onPlatformViewCreated: created,
                      )
                    : Platform.isMacOS
                    ? AppKitView(
                        key: key,
                        viewType: 'navo/telegram_widget',
                        creationParams: params,
                        creationParamsCodec: const StandardMessageCodec(),
                        onPlatformViewCreated: created,
                      )
                    : AndroidView(
                        key: key,
                        viewType: 'navo/telegram_widget',
                        creationParams: params,
                        creationParamsCodec: const StandardMessageCodec(),
                        onPlatformViewCreated: created,
                      ),
              );
            },
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }
}
