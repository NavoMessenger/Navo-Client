import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_windows/webview_windows.dart' as win;

import '../components/navo_feedback.dart';
import '../platform/widget_storage.dart';

typedef WidgetHostCommand = Future<void> Function(String method, Object? args);

/// WebView2 contains the official *trusted host*, never a bot page. The SDK
/// runs widget code in a bounded QuickJS worker and validates every render op.
class TelegramWidgetWindows extends StatefulWidget {
  const TelegramWidgetWindows({
    super.key,
    required this.params,
    required this.onEvent,
    required this.onCreated,
  });
  final Map<String, Object?> params;
  final Future<Object?> Function(MethodCall) onEvent;
  final ValueChanged<WidgetHostCommand> onCreated;
  @override
  State<TelegramWidgetWindows> createState() => _TelegramWidgetWindowsState();
}

class _TelegramWidgetWindowsState extends State<TelegramWidgetWindows> {
  final _controller = win.WebviewController();
  StreamSubscription<dynamic>? _messages;
  HttpServer? _server;
  bool _disposed = false, _ready = false;
  String? _error;
  bool _nativeDisposed = false;
  Future<void> _disposeController() async {
    if (_nativeDisposed || !_controller.value.isInitialized) return;
    _nativeDisposed = true;
    await _controller.dispose();
  }

  final _token = List.generate(
    24,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  String get _key => widget.params['storageKey'] as String;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _send(String method, Object? args) async {
    if (!_disposed && _ready) {
      await _controller.postWebMessage(
        jsonEncode({'method': method, 'args': args}),
      );
    }
  }

  Future<void> _start() async {
    try {
      final storage = await WidgetStorageControl.loadWindows(_key);
      if (_disposed) return;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (_disposed) {
        await server.close(force: true);
        return;
      }
      _server = server;
      server.listen((request) async {
        final response = request.response;
        response.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
        response.headers.set('Cross-Origin-Embedder-Policy', 'require-corp');
        response.headers.set('Cross-Origin-Resource-Policy', 'same-origin');
        response.headers.set('Cache-Control', 'no-store');
        response.headers.set('X-Content-Type-Options', 'nosniff');
        final path = request.uri.path;
        if (request.method != 'GET' ||
            !path.startsWith('/$_token/') ||
            path.contains('..')) {
          response.statusCode = HttpStatus.notFound;
        } else {
          final relative = path.substring(_token.length + 2);
          if (relative != 'index.html' &&
              !RegExp(
                r'^assets/[a-zA-Z0-9_.-]+\.(js|wasm)$',
              ).hasMatch(relative)) {
            response.statusCode = HttpStatus.notFound;
          } else {
            try {
              final bytes = await rootBundle.load(
                'assets/telegram_widget/$relative',
              );
              response.headers.contentType = ContentType.parse(
                relative.endsWith('.wasm')
                    ? 'application/wasm'
                    : relative.endsWith('.js')
                    ? 'text/javascript'
                    : 'text/html',
              );
              response.add(
                bytes.buffer.asUint8List(
                  bytes.offsetInBytes,
                  bytes.lengthInBytes,
                ),
              );
            } catch (_) {
              response.statusCode = HttpStatus.notFound;
            }
          }
        }
        await response.close();
      });
      await _controller.initialize();
      if (_disposed) {
        await _disposeController();
        return;
      }
      await _controller.setBackgroundColor(Colors.transparent);
      if (_disposed) {
        await _disposeController();
        return;
      }
      await _controller.setPopupWindowPolicy(win.WebviewPopupWindowPolicy.deny);
      if (_disposed) {
        await _disposeController();
        return;
      }
      _messages = _controller.webMessage.listen((raw) async {
        if (_disposed) return;
        try {
          final event = raw is String ? jsonDecode(raw) as Map : raw as Map;
          final method = event['method'] as String;
          final args = event['args'];
          if (method == 'ready') {
            _ready = true;
            await _send('init', {...widget.params, 'storage': storage});
            if (!_disposed) widget.onCreated(_send);
          } else if (method == 'storage' && args is Map) {
            await WidgetStorageControl.saveWindows(
              _key,
              args['area'] as String,
              Map<String, String>.from(args['values'] as Map),
            );
          } else if (method == 'watch') {
            await widget.onEvent(MethodCall('watch', args));
          } else {
            final id = event['request'];
            try {
              final answer = await widget.onEvent(MethodCall(method, args));
              if (id != null) {
                await _send('response', {'id': id, 'result': answer});
              }
            } catch (_) {
              if (id != null) {
                await _send('response', {'id': id, 'error': true});
              }
            }
          }
        } catch (_) {
          /* Unrecognized host messages have no authority. */
        }
      });
      await _controller.loadUrl(
        'http://127.0.0.1:${server.port}/$_token/index.html',
      );
      if (mounted) setState(() {});
    } catch (_) {
      await _disposeController();
      await _server?.close(force: true);
      if (mounted) {
        setState(() => _error = widget.params['failedLabel'] as String? ?? '');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Semantics(
            liveRegion: true,
            child: Text(_error!, textAlign: TextAlign.center),
          ),
        ),
      );
    }
    if (!_controller.value.isInitialized) {
      return const Center(child: NavoBusyIndicator());
    }
    return win.Webview(
      _controller,
      permissionRequested: (_, _, _) => win.WebviewPermissionDecision.deny,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_messages?.cancel());
    // Disposing WebView2 destroys its worker and renderer as well.
    unawaited(_disposeController());
    unawaited(_server?.close(force: true));
    super.dispose();
  }
}
