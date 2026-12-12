// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import 'build_runtime.dart';

part 'build_support.dart';
part 'platforms/android.dart';
part 'platforms/ios.dart';
part 'platforms/macos.dart';
part 'platforms/windows.dart';

enum Target { android, ios, macos, windows }

enum Arch { amd64, arm64, arm }

extension TargetExt on Target {
  bool get canBuildAppOnHost {
    switch (this) {
      case Target.android:
        return true;
      case Target.ios:
      case Target.macos:
        return Platform.isMacOS;
      case Target.windows:
        return Platform.isWindows;
    }
  }

  String get hostRequirement {
    switch (this) {
      case Target.android:
        return 'any host with Android SDK/NDK';
      case Target.ios:
      case Target.macos:
        return 'macOS';
      case Target.windows:
        return 'Windows';
    }
  }
}

class BuildItem {
  final Target target;
  final Arch arch;
  final String? androidAbi;
  final String? flutterTargetPlatform;

  const BuildItem({
    required this.target,
    required this.arch,
    this.androidAbi,
    this.flutterTargetPlatform,
  });
}

abstract class PlatformBuildCommand extends Command<void> {
  PlatformBuildCommand() {
    argParser.addOption(
      'out',
      allowed: ['native', 'app'],
      defaultsTo: 'app',
      help: 'native = TDLib only; app = Flutter release package (default)',
    );
    argParser.addFlag(
      'skip-native',
      help:
          'Skip native builds and reuse existing artifacts (TDLib/OpenSSL; '
          'on iOS this also skips libwebrtc + ntgcalls)',
    );
    argParser.addOption(
      'build-number',
      help: 'Use a specific UTC build hour in YYMMDDHH format.',
    );
    argParser.addFlag(
      'overwrite',
      help:
          'Allow replacing existing dist artifacts for this version/build number.',
    );
    argParser.addFlag(
      'gen-secrets',
      help: 'Run scripts/gen-secrets.sh from repo-root .env before building',
    );
  }

  late String buildNumber;

  Future<void> preflight() async {
    assertCanBuildApp();
    Build.overwriteArtifacts = argResults!['overwrite'] as bool;
    final explicit = argResults!['build-number'] as String?;
    if (explicit != null) validateBuildNumber(explicit);
    if (outMode != 'app') return;
    // Diagnose missing tools/configuration before any native compilation.
    for (final tool in [
      'flutter',
      'git',
      if (target == Target.ios || target == Target.macos) ...[
        'xcodebuild',
        'xcrun',
        'pod',
      ],
      if (target == Target.macos) ...['ruby', 'codesign', 'hdiutil'],
      if (!skipNative) 'bash',
    ]) {
      if (Build._which(tool) == null)
        throw StateError('Required build tool not found: $tool');
    }
    await Build.ensureSecrets(genSecrets: genSecrets);
    buildNumber = explicit ?? utcBuildNumber(DateTime.now());
    final version = await Build.readAppVersion();
    final prefix = 'navo-$version+$buildNumber-';
    final dist = Directory(Build.distDir);
    if (!(argResults!['overwrite'] as bool) &&
        dist.existsSync() &&
        dist.listSync().any((file) {
          final name = p.basename(file.path);
          if (!name.startsWith(prefix)) return false;
          // A coordinated release may reuse one CI number across platforms.
          return switch (target) {
            Target.android => name.endsWith('.apk') || name.endsWith('.aab'),
            Target.ios => name.startsWith('${prefix}ios.'),
            Target.macos => name.startsWith('${prefix}macos-'),
            Target.windows => name.startsWith('${prefix}windows'),
          };
        })) {
      throw StateError(
        'Artifacts already exist for $version+$buildNumber. Choose another --build-number or use --overwrite.',
      );
    }
    print('Release build number: $buildNumber');
  }

  Target get target;

  @override
  String get name => target.name;

  @override
  String get description => 'Build Navo for ${target.name}';

  bool get skipNative => argResults!['skip-native'] as bool;

  bool get genSecrets => argResults!['gen-secrets'] as bool;

  String get outMode => argResults!['out'] as String;

  void assertCanBuildApp() {
    if (outMode != 'app') return;
    if (!target.canBuildAppOnHost) {
      throw StateError(
        'Cannot package ${target.name} on ${Platform.operatingSystem}. '
        'Run on ${target.hostRequirement}, or use --out=native.',
      );
    }
  }
}

Future<void> main(List<String> args) async {
  if (Platform.isWindows &&
      args.isNotEmpty &&
      args.first == 'windows' &&
      !args.contains('--help') &&
      !args.contains('-h') &&
      Platform.environment['NAVO_WINDOWS_ENV_READY'] != '1') {
    try {
      await Build.exec([
        Build.resolveWindowsPowerShell(),
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        p.join(Build.repoRoot, 'scripts', 'prepare-windows-build.ps1'),
        '-DartPath',
        Platform.resolvedExecutable,
        '-SetupPath',
        Platform.script.toFilePath(),
        '-ArgumentsBase64',
        base64Encode(utf8.encode(jsonEncode(args))),
      ], name: 'prepare Windows build environment');
    } on StateError catch (e) {
      stderr.writeln('ERROR: ${e.message}');
      exitCode = 1;
    }
    return;
  }
  final runner = CommandRunner<void>(
    'setup',
    'Build and package Navo (TDLib + Flutter)',
  );
  runner.addCommand(AndroidCommand());
  runner.addCommand(IosCommand());
  runner.addCommand(MacosCommand());
  runner.addCommand(WindowsCommand());
  try {
    await runner.run(args);
  } on UsageException catch (e) {
    stderr.writeln(e);
    exitCode = 64;
  } on ArgumentError catch (e) {
    stderr.writeln('ERROR: ${e.message}');
    exitCode = 64;
  } on StateError catch (e) {
    stderr.writeln('ERROR: ${e.message}');
    exitCode = 1;
  }
}
