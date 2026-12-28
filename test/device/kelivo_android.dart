// Dedicated QA target for an empty Android emulator. Never used by lib/main.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _terminal = MethodChannel('navo/linux_terminal');
const _tasks = MethodChannel('app.scheduled_notifications');
const _tools = MethodChannel('app.device_tools');
const _session = {'session': 'qa-linux'};
void note(String text) => debugPrint('NAVOCHECK $text');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isAndroid || const bool.fromEnvironment('dart.vm.product'))
    return;
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Navo Android QA'))),
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  final dir = Directory('/data/user/0/im.navo.app/files');
  await dir.create(recursive: true);
  // Merely a synthetic file inside the clean emulator.
  final marker = File('${dir.path}/navo-qa-host-only');
  await marker.writeAsString('local-only');
  final mode = File('${dir.path}/qa-mode');
  final action = await mode.exists()
      ? (await mode.readAsString()).trim()
      : 'terminal';
  note('start $action');
  try {
    if (action == 'usage' || action == 'settings') {
      final allowed = await _tools.invokeMethod<bool>(
        'hasUsageStatsPermission',
      );
      note('usage allowed=$allowed');
      if (action == 'settings') {
        await _tools.invokeMethod<void>('openUsageAccessSettings');
      } else if (allowed == true) {
        final details =
            jsonDecode(
                  (await _tools.invokeMethod<String>(
                    'getScreenTime',
                    '{"range":"today","top":3}',
                  ))!,
                )
                as Map;
        note(
          'usage report fields=${details.keys.join(",")} ok=${!details.containsKey("error")}',
        );
      }
    } else if (action == 'alarm' || action == 'reboot') {
      final now = DateTime.now().millisecondsSinceEpoch;
      Future<void> arm(String id, int ms) async {
        final ok = await _tasks.invokeMethod<bool>('schedule', {
          'runId': 'navo.ai.v1.1.$id',
          'at': now + ms,
          'body': 'Navo QA $id',
        });
        if (ok != true) throw StateError('schedule');
      }

      await arm('cancelled', 18000);
      await arm('delivered', action == 'reboot' ? 78000 : 25000);
      await _tasks.invokeMethod<void>('cancel', 'navo.ai.v1.1.cancelled');
      final ids = await _tasks.invokeListMethod<String>('pending');
      note('pending=$ids');
    } else if (action == 'purge') {
      await _tasks.invokeMethod<void>('purgeAccount', 1);
      note('purge=${await _tasks.invokeListMethod<String>("pending")}');
    } else if (action == 'terminal') {
      note(
        'available=${await _terminal.invokeMethod<bool>("available", _session)}',
      );
      var output = '';
      final done = Completer<void>();
      _terminal.setMethodCallHandler((call) async {
        if (call.method == 'output') {
          output += utf8.decode(
            call.arguments['data'] as Uint8List,
            allowMalformed: true,
          );
        } else if (call.method == 'exit' && !done.isCompleted) {
          done.complete();
        }
      });
      await _terminal.invokeMethod<bool>('open', _session);
      await _terminal.invokeMethod<void>('resize', {
        ..._session,
        'cols': 73,
        'rows': 27,
      });
      const command =
          'echo QA_BEGIN; cat /etc/alpine-release; uname -m; stty size; echo OK > /tmp/test; cat /tmp/test; test ! -r /data/user/0/im.navo.app/files/navo-qa-host-only && echo ISOLATED; echo QA_END; exit\r';
      await _terminal.invokeMethod<void>('write', {
        ..._session,
        'data': utf8.encode(command),
      });
      await done.future.timeout(const Duration(seconds: 18));
      note('shell=${output.replaceAll(RegExp(r"[\r\n]+"), "|").takeLast(530)}');
    }
    note('done $action');
  } catch (e) {
    note(
      'failed $action ${e.runtimeType} ${e is PlatformException ? e.code : ""}',
    );
  }
}

extension on String {
  String takeLast(int n) => length > n ? substring(length - n) : this;
}
