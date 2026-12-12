//
//  mini_app_webview.dart
//
//  Cross-platform WebView host for Mini Apps.
//

import 'dart:async';

import 'package:flutter/material.dart';

import 'mini_app_webview_factory.dart';
import 'mini_app_webview_host.dart';

export 'mini_app_webview_factory.dart'
    show canHostMiniAppWebView, supportsMiniAppWebView;
export 'mini_app_webview_host.dart' show MiniAppBridgeMessageCallback;

/// Imperative handle for running JS inside the Mini App WebView.
class MiniAppWebViewHandle {
  Future<void> Function(String script)? _runner;
  Future<void> Function()? _reloader;
  Future<void> Function()? _disposer;

  Future<void> runJavaScript(String script) async {
    final runner = _runner;
    if (runner != null) await runner(script);
  }

  Future<void> reload() async {
    final reloader = _reloader;
    if (reloader != null) await reloader();
  }

  Future<void> disposeSession() async {
    final disposer = _disposer;
    _disposer = null;
    if (disposer != null) await disposer();
  }

  void _attach({
    required Future<void> Function(String script) runner,
    required Future<void> Function() reloader,
    required Future<void> Function() disposer,
  }) {
    _runner = runner;
    _reloader = reloader;
    _disposer = disposer;
  }

  void _detach() {
    _runner = null;
    _reloader = null;
    _disposer = null;
  }
}

class MiniAppWebView extends StatefulWidget {
  const MiniAppWebView({
    super.key,
    required this.url,
    required this.onBridgeMessage,
    this.handle,
    this.onPageStarted,
    this.onPageFinished,
    this.onLoadError,
    this.onInitFailed,
  });

  final String url;
  final MiniAppBridgeMessageCallback onBridgeMessage;
  final MiniAppWebViewHandle? handle;
  final ValueChanged<String>? onPageStarted;
  final ValueChanged<String>? onPageFinished;
  final ValueChanged<String>? onLoadError;

  /// Fatal WebView bootstrap failure (e.g. missing WebView2). Distinct from
  /// per-resource [onLoadError].
  final ValueChanged<Object>? onInitFailed;

  @override
  State<MiniAppWebView> createState() => _MiniAppWebViewState();
}

class _MiniAppWebViewState extends State<MiniAppWebView> {
  MiniAppWebViewSession? _session;
  var _ready = false;
  var _sessionClosed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _attachHandle();
    unawaited(_init());
  }

  @override
  void didUpdateWidget(covariant MiniAppWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.handle != widget.handle) {
      oldWidget.handle?._detach();
      _attachHandle();
    }
  }

  void _attachHandle() {
    widget.handle?._attach(
      runner: runJavaScript,
      reloader: reload,
      disposer: _disposeSession,
    );
  }

  Future<void> _init() async {
    final session = createMiniAppWebViewSession();
    if (session == null) {
      final error = StateError('Mini App WebView is not supported');
      if (mounted) {
        setState(() => _error = error.toString());
        widget.onInitFailed?.call(error);
      }
      return;
    }
    try {
      await session.start(
        url: widget.url,
        onBridgeMessage: widget.onBridgeMessage,
        onPageStarted: widget.onPageStarted,
        onPageFinished: widget.onPageFinished,
        onLoadError: widget.onLoadError,
      );
      if (!mounted || _sessionClosed) {
        await session.dispose();
        return;
      }
      _session = session;
      setState(() => _ready = true);
    } catch (e) {
      await session.dispose();
      if (mounted && !_sessionClosed) {
        setState(() => _error = e.toString());
        widget.onInitFailed?.call(e);
      }
    }
  }

  Future<void> runJavaScript(String script) async {
    await _session?.runJavaScript(script);
  }

  Future<void> reload() async {
    await _session?.reload();
  }

  Future<void> _disposeSession({bool updateState = true}) async {
    _sessionClosed = true;
    final session = _session;
    _session = null;
    if (updateState && mounted) setState(() => _ready = false);
    await session?.dispose();
  }

  @override
  void dispose() {
    widget.handle?._detach();
    unawaited(_disposeSession(updateState: false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return const SizedBox.shrink();
    }
    if (!_ready || _session == null) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    return _session!.build(context);
  }
}
