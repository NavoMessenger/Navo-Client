import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/miniapp/mini_app_webview.dart';
import 'package:navo/miniapp/mini_app_webview_host.dart';

class _Session implements MiniAppWebViewSession {
  late final started = Completer<void>();
  var loads = 0;
  var disposals = 0;
  var reloads = 0;
  late ValueChanged<String> message;
  late ValueChanged<String> finished;
  late ValueChanged<String> navigating;

  @override
  Future<void> start({
    required String url,
    required MiniAppBridgeMessageCallback onBridgeMessage,
    ValueChanged<String>? onPageStarted,
    ValueChanged<String>? onPageFinished,
    ValueChanged<String>? onLoadError,
  }) {
    loads++;
    message = onBridgeMessage;
    finished = onPageFinished!;
    navigating = onPageStarted!;
    return started.future;
  }

  @override
  Widget build(BuildContext context) => const Text('host');
  @override
  Future<void> dispose() async {
    disposals++;
  }

  @override
  Future<void> reload() async {
    reloads++;
  }

  @override
  Future<void> runJavaScript(String script) async {
    throw Exception('document replaced');
  }
}

void main() {
  late _Session session;
  late MiniAppWebViewHandle handle;
  late List<String> events;
  setUp(() {
    session = _Session();
    handle = MiniAppWebViewHandle();
    events = [];
  });
  Widget app() => MaterialApp(
    home: MiniAppWebView(
      url: 'https://example.invalid/',
      sessionFactory: () => session,
      handle: handle,
      onBridgeMessage: events.add,
      onHostReady: () => events.add('mounted'),
      onPageFinished: (_) => events.add('loaded'),
      onInitFailed: (_) => events.add('failed'),
    ),
  );
  testWidgets('slow page and redirects keep a single mounted host', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    session.started.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('host'), findsOneWidget);
    expect(events, ['mounted']);
    for (var i = 0; i < 3; i++) {
      session.navigating('redirect$i');
      await tester.pumpWidget(app());
      await tester.pump(const Duration(seconds: 3));
    }
    await handle.runJavaScript('test');
    session.finished('final');
    expect(events, ['mounted', 'loaded']);
    expect(session.loads, 1);
    expect(session.reloads, 0);
    await handle.reload();
    expect(session.reloads, 1);
  });
  testWidgets('close during initialization ignores late callbacks', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await handle.disposeSession();
    session.message('web_app_close');
    session.finished('late');
    session.started.complete();
    await tester.pumpWidget(const SizedBox());
    expect(events, isEmpty);
    expect(session.disposals, 1);
  });
  testWidgets('init failure releases once without reporting readiness', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    session.started.completeError(StateError('startup'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(events, ['failed']);
    expect(session.disposals, 1);
  });
}
