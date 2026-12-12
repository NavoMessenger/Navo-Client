import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'macOS startup raises the soft descriptor budget within the hard limit',
    () async {
      final source = File(
        'macos/Runner/MainFlutterWindow.swift',
      ).readAsStringSync();
      final start = source.indexOf('enum NavoFileDescriptorBudget');
      final end = source.indexOf('/// Process-lifetime ownership', start);
      expect(start, greaterThanOrEqualTo(0));
      expect(end, greaterThan(start));
      final launch = source.substring(
        source.indexOf('override func awakeFromNib'),
      );
      expect(
        launch.indexOf('NavoFileDescriptorBudget.prepare()'),
        lessThan(launch.indexOf('FlutterViewController()')),
      );

      final directory = await Directory.systemTemp.createTemp(
        'navo-fd-budget-',
      );
      try {
        final fixture = File('${directory.path}/budget.swift');
        await fixture.writeAsString('''import Foundation
import Darwin
${source.substring(start, end)}
var limits = rlimit()
precondition(getrlimit(RLIMIT_NOFILE, &limits) == 0)
let mode = CommandLine.arguments[1]
limits.rlim_cur = mode == "higher" ? 8192 : 256
if mode == "capped" { limits.rlim_max = 512 }
precondition(setrlimit(RLIMIT_NOFILE, &limits) == 0)
precondition(NavoFileDescriptorBudget.prepare())
precondition(getrlimit(RLIMIT_NOFILE, &limits) == 0)
let expected: rlim_t = mode == "higher" ? 8192 : (mode == "capped" ? 512 : 4096)
precondition(limits.rlim_cur == expected)
precondition(NavoFileDescriptorBudget.prepare())
precondition(getrlimit(RLIMIT_NOFILE, &limits) == 0)
precondition(limits.rlim_cur == expected)
''');
        final binary = '${directory.path}/budget';
        final compiled = await Process.run('xcrun', [
          'swiftc',
          fixture.path,
          '-o',
          binary,
        ]);
        expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
        for (final mode in ['normal', 'higher', 'capped']) {
          final result = await Process.run(binary, [mode]);
          expect(result.exitCode, 0, reason: '$mode: ${result.stderr}');
        }
      } finally {
        await directory.delete(recursive: true);
      }
    },
    skip: !Platform.isMacOS,
  );
}
