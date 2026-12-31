import 'dart:io';

import '../setup.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void main(List<String> args) {
  if (args.contains('--probe-ci')) {
    final flags = Build.dartDefines(gitCommit: 'test', stamp: '1', dotEnv: {});
    check(
      !flags.contains('--dart-define=NAVO_NVIDIA_API_KEY=synthetic-ci-key'),
      'Repository secret reached the compiler',
    );
    return;
  }
  for (final key in ['', '   ', 'synthetic-ci-key']) {
    final result = Process.runSync(
      Platform.resolvedExecutable,
      [Platform.script.toFilePath(), '--probe-ci'],
      environment: {
        'NAVO_REQUIRE_BUILTIN_AI': 'true',
        'NAVO_NVIDIA_API_KEY': key,
      },
    );
    check(result.exitCode == 0, 'Unexpected result for required CI credential');
    check(
      !'${result.stdout}${result.stderr}'.contains('synthetic-ci-key'),
      'The compiler log included the credential value',
    );
  }

  final market = Build.dartDefines(
    gitCommit: 'test',
    stamp: '1',
    dotEnv: {},
    overrides: {
      'NAVO_TON_MARKET': 'true',
      'NAVO_TON_TESTNET_ORIGIN': 'https://ton-testnet.navo.im',
    },
  );
  check(market.contains('--dart-define=NAVO_TON_MARKET=true'), 'No market');
  for (final origin in [
    '',
    'https://other.example',
    'http://ton-testnet.navo.im',
  ]) {
    var rejected = false;
    try {
      Build.dartDefines(
        gitCommit: 'test',
        stamp: '1',
        dotEnv: {},
        overrides: {
          'NAVO_TON_MARKET': 'true',
          'NAVO_TON_TESTNET_ORIGIN': origin,
        },
      );
    } on StateError {
      rejected = true;
    }
    check(rejected, 'Missing or conflicting market origin');
  }
  final play = Build.dartDefines(
    gitCommit: 'test-sha',
    stamp: '26111108',
    dotEnv: {
      'STORE_CHANNEL': 'global',
      'NAVO_PLUS_PLAY_BILLING': 'false',
      'GIT_COMMIT': 'placeholder',
      'CI_BUILD_STAMP': 'placeholder',
      'BUILD_TEST_VALUE': 'a=b',
      'BUILD_TEST_PLACEHOLDER': '<unset>',
      'SENTRY_AUTH_TOKEN': 'synthetic-sentry-token',
      'IOS_CERTIFICATE_B64': 'synthetic-certificate',
      'MACOS_CERTIFICATE_PASSWORD': 'synthetic-password',
      'FIREBASE_CONFIG_B64': 'synthetic-config',
      'WINDOWS_CERTIFICATE_PASSWORD': 'synthetic-password',
      'NAVO_NVIDIA_API_KEY': 'synthetic-nvidia-key',
    },
    overrides: AndroidCommand.playDartDefines,
  );
  final keys = play.map((arg) => arg.split('=').sublist(0, 2).join('='));
  check(keys.toSet().length == play.length, 'Duplicate dart-define key');
  check(
    play.contains('--dart-define=STORE_CHANNEL=play'),
    'Wrong Play channel',
  );
  check(
    play.contains('--dart-define=NAVO_PLUS_PLAY_BILLING=true'),
    'Play billing disabled',
  );
  check(
    play.contains('--dart-define=GIT_COMMIT=test-sha'),
    'Computed commit overridden',
  );
  check(
    play.contains('--dart-define=CI_BUILD_STAMP=26111108'),
    'Computed stamp overridden',
  );
  check(
    play.contains('--dart-define=BUILD_TEST_VALUE=a=b'),
    'Value with equals was changed',
  );
  check(
    !play.any((arg) => arg.contains('BUILD_TEST_PLACEHOLDER')),
    'Placeholder injected',
  );

  check(
    !play.contains('--dart-define=NAVO_NVIDIA_API_KEY=synthetic-nvidia-key'),
    'NVIDIA key leaked',
  );
  check(
    !play.any(
      (arg) =>
          arg.contains('SENTRY_') ||
          arg.contains('CERTIFICATE_') ||
          arg.contains('FIREBASE_CONFIG_'),
    ),
    'Build-only credentials leaked into Dart defines',
  );

  final ordinary = Build.dartDefines(
    gitCommit: 'test-sha',
    stamp: '26111108',
    dotEnv: {'BUILD_TEST_VALUE': 'preserved'},
  );
  check(
    ordinary.contains('--dart-define=BUILD_TEST_VALUE=preserved'),
    'Ordinary config changed',
  );
  check(
    !ordinary.any((arg) => arg.contains('STORE_CHANNEL=')),
    'Play policy leaked into other targets',
  );

  final empty = Build.dartDefines(
    gitCommit: 'test-sha',
    stamp: '26111108',
    dotEnv: {},
  );
  check(empty.length == 2, 'Unexpected flags without configured values');
  print('dart-define regression checks passed');
}
