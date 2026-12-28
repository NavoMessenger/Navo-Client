import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:Kelivo/features/home/pages/home_page.dart' show HomePage;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/ai/ai_assistant_view.dart';
import 'package:navo/ai/client/connect_model.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:Kelivo/core/providers/external_mounts_provider.dart';
import 'package:Kelivo/core/models/environment_state.dart';
import 'package:Kelivo/core/providers/environment_provider.dart';
import 'package:Kelivo/features/settings/pages/mobile_background_settings_page.dart';
import 'package:Kelivo/main.dart' show ClientPage, KelivoPane;
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';
import 'package:Kelivo/core/services/sandbox/ios_ish_runtime.dart';
import 'package:Kelivo/core/services/workspace/workspace_runtime.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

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

// Separate entry point. Never attach the test driver to a user's account.
final key = GlobalKey();
late Directory qa;
late LiveWidgetController driver;
late SummaryController summary;
int calls = 0;
Future<void> wait(int ms) => Future.delayed(Duration(milliseconds: ms));
void logLine(Object? text) {
  File('${qa.path}/events.txt').writeAsStringSync(
    '${DateTime.now().toIso8601String()} $text\n',
    mode: FileMode.append,
    flush: true,
  );
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final identity = await PackageInfo.fromPlatform();
  if (identity.packageName != 'im.navo.review.kelivo') return;
  qa = await Directory(
    '${(await getApplicationDocumentsDirectory()).path}/QA',
  ).create(recursive: true);
  logLine('start ${identity.packageName} ${identity.version}');
  driver = LiveWidgetController(binding);
  FlutterError.onError = (error) => logLine(
    'FlutterError ${error.exceptionAsString().split('\n').first} ${error.stack.toString().split('\n').take(3).join(' ')}',
  );
  ui.PlatformDispatcher.instance.onError = (e, s) {
    logLine('error $e ${s.toString().split('\n').take(3)}');
    return true;
  };
  Intl.defaultLocale = 'zh_CN';
  final prefs = await SharedPreferences.getInstance();
  final scope = LocalAccountScope.forTesting(prefs, 2);
  summary = SummaryController(prefs, scope: scope);
  final accounts = _SignedIn();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 19876);
  server.listen((r) async {
    final body = await utf8.decoder.bind(r).join();
    calls++;
    logLine('loopback $calls ${r.uri.path} bytes ${body.length}');
    final res = r.response;
    if (r.uri.path.endsWith('/models')) {
      res.headers.contentType = ContentType.json;
      res.write(
        jsonEncode({
          'data': [
            {'id': 'navo-local-check', 'object': 'model'},
          ],
        }),
      );
    } else {
      const text = 'Navo 测试回复。\\n\\n**摘要**：界面、附件与引用。';
      const usage = {
        'prompt_tokens': 17,
        'completion_tokens': 13,
        'total_tokens': 30,
        'prompt_tokens_details': {'cached_tokens': 4},
      };
      final stream =
          body.contains('"stream":true') || body.contains('"stream": true');
      if (stream) {
        res.headers.set('Content-Type', 'text/event-stream; charset=utf-8');
        for (final delta in ['Navo ', '测试回复。\n\n', '**摘要**', ' · 本地回放']) {
          res.write(
            'data: ${jsonEncode({
              'id': 'local-$calls',
              'object': 'chat.completion.chunk',
              'model': 'navo-local-check',
              'choices': [
                {
                  'index': 0,
                  'delta': {'role': 'assistant', 'content': delta},
                  'finish_reason': null,
                },
              ],
            })}\n\n',
          );
          await res.flush();
          if (delta == 'Navo ' && body.contains('Navo-LIVE-TEST')) {
            // Keep an actual stream active long enough to inspect the lock screen.
            logLine('live sample streaming');
            await Future<void>.delayed(const Duration(seconds: 110));
          }
          await wait(body.contains('SLOW') ? 3000 : 80);
        }
        res.write(
          'data: ${jsonEncode({
            'choices': [
              {'index': 0, 'delta': {}, 'finish_reason': 'stop'},
            ],
            'usage': usage,
          })}\n\ndata: [DONE]\n\n',
        );
      } else {
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': text},
                'finish_reason': 'stop',
              },
            ],
            'usage': usage,
          }),
        );
      }
    }
    await res.close();
  });
  final palette = AppColors.light;
  runApp(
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
            ),
          ),
          home: AiAssistantView(onBack: () {}),
        ),
      ),
    ),
  );

  final inbox = File('${qa.path}/plan.json');
  await wait(1800);
  await snapshot('boot');
  while (true) {
    await wait(300);
    if (!inbox.existsSync()) continue;
    List plan;
    try {
      plan = jsonDecode(inbox.readAsStringSync()) as List;
    } catch (_) {
      continue;
    }
    inbox.deleteSync();
    for (final step in plan) {
      logLine('RUN $step');
      try {
        await perform(step as String).timeout(const Duration(seconds: 55));
        logLine('OK $step');
      } catch (e, stack) {
        logLine('FAILED $step $e ${stack.toString().split('\n').take(3)}');
        await snapshot('failed');
        break;
      }
    }
    logLine(
      'DONE calls=$calls usage=${summary.aiUsageRequests} active=${ClientAccess.active?.valid}',
    );
  }
}

Future<void> snapshot(String name) async {
  if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(name))
    throw StateError('invalid name');
  await driver.pump(const Duration(milliseconds: 260));
  final frame = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await frame.toImage(pixelRatio: 1.5);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  await File('${qa.path}/$name.png').writeAsBytes(data!.buffer.asUint8List());
  image.dispose();
  final strings = find
      .byType(Text)
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .whereType<String>()
      .where((s) => s.length < 75)
      .take(45)
      .join('|');
  logLine('screen $name $strings');
}

Future<void> touch(Finder finder) async {
  if (finder.evaluate().isEmpty) throw StateError('absent $finder');
  await driver.ensureVisible(finder.first);
  await wait(260);
  await driver.tap(finder.first);
  await wait(540);
}

Future<void> fill(Finder target, String text) async {
  final widget = target.first.evaluate().single;
  final e = widget.widget is EditableText
      ? widget
      : find
            .descendant(of: target.first, matching: find.byType(EditableText))
            .evaluate()
            .first;
  final state = (e as StatefulElement).state as EditableTextState;
  state.widget.focusNode.requestFocus();
  await wait(150);
  state.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
  );
  await wait(230);
}

Future<void> perform(String step) async {
  final op = step.split(':').first;
  final arg = step.contains(':') ? step.substring(op.length + 1) : '';
  final coords = arg.split(',').map((e) => double.tryParse(e) ?? 0).toList();
  final pos = Offset(coords.first, coords.last);
  switch (op) {
    case 'wait':
      await wait(int.parse(arg));
      return;
    case 'shot':
      await snapshot(arg);
      return;
    case 'tap':
      await driver.tapAt(pos);
      break;
    case 'long':
      await driver.longPressAt(pos);
      break;
    case 'drag':
      await driver.dragFrom(
        Offset(coords[0], coords[1]),
        Offset(coords[2], coords[3]),
      );
      break;
    case 'text':
      await touch(find.text(arg));
      break;
    case 'match':
      await touch(find.textContaining(arg));
      break;
    case 'key':
      await touch(find.byKey(ValueKey(arg)));
      break;
    case 'menu':
      await touch(find.byKey(const ValueKey('navo-ai-menu')));
      break;
    case 'back':
      if (KelivoPane.canPop) {
        await KelivoPane.pop();
      } else {
        await driver.binding.handlePopRoute();
      }
      break;
    case 'background':
      final home = find.byType(HomePage, skipOffstage: false).evaluate().first;
      unawaited(
        Navigator.of(home).push(
          MaterialPageRoute<void>(
            builder: (_) => const MobileBackgroundSettingsPage(),
          ),
        ),
      );
      break;
    case 'settings':
      unawaited(KelivoPane.settings());
      break;
    case 'route':
      unawaited(KelivoPane.open(ClientPage.values.byName(arg)));
      break;
    case 'custom':
      await touch(find.byType(DropdownButtonFormField<String>));
      await touch(find.byType(DropdownMenuItem<String>).last);
      await fill(
        find.byKey(const ValueKey('ai-endpoint')),
        'http://127.0.0.1:19876/v1',
      );
      await fill(find.byKey(const ValueKey('ai-model')), 'navo-local-check');
      FocusManager.instance.primaryFocus?.unfocus();
      break;
    case 'save':
      await touch(find.byType(NavoGlassButton));
      break;
    case 'input':
      await fill(find.byType(EditableText).last, arg);
      break;
    case 'hide':
      FocusManager.instance.primaryFocus?.unfocus();
      break;
    case 'assert':
      if (find.textContaining(arg).evaluate().isEmpty)
        throw StateError('missing $arg');
      break;
    case 'check':
      logLine(
        'Home=${find.byType(HomePage).evaluate().length}, first=${find.byType(ConnectModel).evaluate().length} size=${MediaQuery.sizeOf(find.byType(Scaffold).first.evaluate().first)}',
      );
      break;
    case 'live':
      const bg = MethodChannel('app.mobile_background');
      if (arg != 'status') {
        logLine(
          await bg.invokeMethod('sync', {
            'enabled': arg == 'on',
            'liveActivity': true,
            'working': '测试中',
            'ids': arg == 'on' ? ['fixture'] : [],
          }),
        );
        await wait(1200);
      }
      logLine(await bg.invokeMethod('getStatus'));
      break;
    case 'device':
      for (final method in [
        'hasCalendarPermission',
        'isHealthDataAvailable',
        'isWeatherKitAvailable',
        'hasUsageStatsPermission',
      ]) {
        try {
          logLine(
            '$method ${await const MethodChannel('app.device_tools').invokeMethod(method)}',
          );
        } catch (e) {
          logLine('$method: $e');
        }
      }
      break;
    case 'share':
      unawaited(
        SharePlus.instance.share(ShareParams(text: 'Navo 本机分享测试 5678')),
      );
      break;
    case 'pending':
      final pending = await const MethodChannel(
        'app.incoming_share',
      ).invokeListMethod('getPendingShares');
      logLine('pending=${pending?.length}');
      break;
    case 'linux':
      await linux(arg);
      break;
    default:
      throw StateError('unknown');
  }
  await wait(500);
}

Future<void> linux(String action) async {
  final e = find.byType(HomePage, skipOffstage: false).evaluate().first;
  final runtimes = e.read<WorkspaceRuntimeProvider>();
  await runtimes.initialization;
  final runtime = runtimes.runtime;
  if (runtime is! IosIshRuntime) throw StateError('missing iSH $runtime');
  final channel = runtime.channel;
  final status = await channel.probe();
  logLine(
    'iSH ${status.installed} ${status.booted} ${status.needsRestart} ${status.rootfsVersion}',
  );
  if (action == 'verifyReady' || action == 'verifyEmpty') {
    final env = e.read<EnvironmentProvider>();
    await env.loaded;
    final present = action == 'verifyReady';
    final state = env.state;
    logLine(
      'environment ${state.phase.name}, versionMatch=${state.version == status.rootfsVersion}, pathMatch=${state.rootfsDir == status.rootfsDir}',
    );
    if (status.installed != present ||
        state.phase !=
            (present
                ? EnvironmentPhase.ready
                : EnvironmentPhase.notInstalled) ||
        (present &&
            (state.rootfsDir != status.rootfsDir ||
                state.version != status.rootfsVersion))) {
      throw StateError('iSH state mismatch');
    }
    return;
  }
  if (action == 'probe') return;
  if (action == 'install') {
    logLine('installed ${(await channel.installRootfs()).ok}');
    return;
  }
  final account = ClientAccess.current.directory;
  final folder = await Directory(
    '${account.path}/workspaces/qa/files',
  ).create(recursive: true);
  if (action == 'ro') {
    final previous = File('${folder.path}/blocked.txt');
    if (previous.existsSync()) await previous.delete();
  }
  final mounts = [
    Mount(host: folder.path, guest: '/workspace', readOnly: action == 'ro'),
  ];
  if (action == 'pty') {
    final session = await runtime.openPty(
      mounts: mounts,
      cwd: '/workspace',
      env: {},
      cols: 36,
      rows: 20,
    );
    final sub = session.output.listen(
      (d) => logLine('pty ${utf8.decode(d, allowMalformed: true)}'),
    );
    await wait(600);
    await session.write(
      Uint8List.fromList(
        utf8.encode('echo QA-PTY-\$((2+3)) > pty.txt; cat pty.txt\r'),
      ),
    );
    await wait(900);
    await session.resize(48, 18);
    await session.close();
    await sub.cancel();
    if ((await File('${folder.path}/pty.txt').readAsString()).trim() !=
        'QA-PTY-5')
      throw StateError('No PTY response');
    return;
  }
  String? external;
  if (action.startsWith('external')) {
    final provider = e.read<ExternalMountsProvider>();
    final active = await provider.resolveMounts();
    if (action == 'externalGone') {
      if (active.isNotEmpty) throw StateError('grant still active');
      external = 'test ! -e /mounts/ReviewFolder/sample.txt';
    } else {
      final grant = active.single;
      if (grant.guest != '/mounts/ReviewFolder' ||
          (await File('${grant.host}/sample.txt').readAsString()) !=
              'Navo review example') {
        throw StateError('not the synthetic directory');
      }
      mounts.add(grant);
      final probe = File('${grant.host}/navo-probe-file.txt');
      if (probe.existsSync()) throw StateError('probe already exists');
      if (action == 'externalRO' && grant.readOnly) {
        external =
            'cat /mounts/ReviewFolder/sample.txt && ! touch /mounts/ReviewFolder/navo-probe-file.txt';
      } else if (action == 'externalRW' && !grant.readOnly) {
        external =
            'cd /mounts/ReviewFolder && echo VERIFIED > navo-probe-file.txt && cat navo-probe-file.txt && rm navo-probe-file.txt';
      } else {
        throw StateError('unexpected access');
      }
    }
  }
  final request = CommandRequest(
    runId: 'qa-${DateTime.now().millisecondsSinceEpoch}',
    command:
        external ??
        (action == 'ro'
            ? 'cat test.txt && ! touch blocked.txt && ! mkdir denied && ! rm test.txt && ! echo denied >> test.txt'
            : 'uname -m; echo Navo > test.txt && cat test.txt; test ! -d /Users'),
    cwd: '/workspace',
    mounts: mounts,
  );
  await for (final evt in runtime.run(request)) {
    if (evt is CommandOutput)
      logLine(utf8.decode(evt.bytes, allowMalformed: true));
    if (evt is CommandExited) {
      logLine('exit ${evt.exitCode}');
      if (evt.exitCode != 0) throw StateError('command');
    }
  }
  if (external != null &&
      mounts.length > 1 &&
      File('${mounts.last.host}/navo-probe-file.txt').existsSync()) {
    throw StateError('probe persisted');
  }
  if (action == 'ro' && File('${folder.path}/blocked.txt').existsSync())
    throw StateError('read-only violation');
  if (action == 'ro' &&
      (Directory('${folder.path}/denied').existsSync() ||
          (await File('${folder.path}/test.txt').readAsString()).trim() !=
              'Navo')) {
    throw StateError('read-only change');
  }
}
