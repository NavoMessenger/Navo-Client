part of '../setup.dart';

class WindowsCommand extends PlatformBuildCommand {
  WindowsCommand() {
    argParser.addOption(
      'arch',
      valueHelp: 'amd64,arm64',
      help: 'Target CPU (default: host).',
    );
    argParser.addFlag(
      'with-ntgcalls',
      defaultsTo: true,
      help:
          'Fetch prebuilt ntgcalls shared libs (call media) into '
          'windows/runner/ntgcalls before Flutter build. Desktop has no '
          'from-source builder; use --no-with-ntgcalls to skip.',
    );
    argParser.addFlag(
      'require-signing',
      negatable: false,
      help: 'Sign the app and installer with the configured Windows identity.',
    );
    argParser.addFlag(
      'portable',
      defaultsTo: true,
      help:
          'Create a portable Windows ZIP in addition to the release directory.',
    );
    argParser.addFlag(
      'installer',
      defaultsTo: true,
      help: 'Build Inno Setup installer (.exe, requires ISCC).',
    );
  }

  @override
  Target get target => Target.windows;

  Future<Arch> resolveArch() async {
    final archName = argResults!['arch'] as String?;
    if (archName != null) {
      return Build.parseDesktopArch(archName);
    }
    return Build.detectHostArch();
  }

  Future<void> buildNative() async {
    await Build.execScript(
      'scripts/build-tdjson-windows.sh',
      name: 'tdjson windows',
    );
    await Build.checkSessionSymbols(
      p.join(Build.repoRoot, 'windows', 'runner', 'tdjson.dll'),
    );
  }

  Future<void> sign(String path) async {
    await Build.exec([
      Build.resolveWindowsPowerShell(),
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      p.join(Build.repoRoot, 'scripts', 'release', 'sign-windows.ps1'),
      path,
    ], name: 'sign and verify Windows executable');
  }

  @override
  Future<void> run() async {
    print('Repo root: ${Build.repoRoot}');
    final arch = await resolveArch();
    print('Windows arch: ${arch.name}');
    await preflight();
    final signRelease = argResults!['require-signing'] as bool;
    if (signRelease &&
        (outMode != 'app' ||
            (Platform.environment['NAVO_WINDOWS_SIGNING_THUMBPRINT'] ?? '')
                .isEmpty)) {
      throw StateError(
        '--require-signing needs an app build and NAVO_WINDOWS_SIGNING_THUMBPRINT.',
      );
    }
    if (outMode == 'app' && arch != await Build.detectHostArch()) {
      throw StateError(
        'Flutter cannot cross-build Windows apps for ${arch.name}.',
      );
    }
    if (outMode == 'app' &&
        (argResults!['installer'] as bool) &&
        Build.findIscc() == null) {
      throw StateError(
        'Inno Setup (ISCC.exe) not found. Install it or use --no-installer.',
      );
    }

    if (outMode == 'native' && genSecrets) {
      await Build.ensureSecrets(genSecrets: true);
    }

    if (!skipNative) {
      await buildNative();
    } else {
      print('Skipping native TDLib build (--skip-native)');
      final dll = p.join(Build.repoRoot, 'windows', 'runner', 'tdjson.dll');
      if (!File(dll).existsSync()) {
        throw StateError('Missing $dll. Remove --skip-native.');
      }
    }

    if (argResults!['with-ntgcalls'] as bool) {
      await Build.execScript(
        'scripts/fetch-ntgcalls-desktop.sh',
        args: ['windows'],
        name: 'fetch ntgcalls',
      );
    }

    if (outMode == 'native') {
      print('Native-only build finished.');
      return;
    }

    assertCanBuildApp();
    final version = await Build.readAppVersion();
    final stamp = buildNumber;
    final sha = await Build.shortGitSha();
    final defines = Build.dartDefines(gitCommit: sha, stamp: stamp);

    await Build.flutterPubGet();
    await Build.ensureFvpWindowsSources();
    await Build.exec([
      Platform.resolvedExecutable,
      'run',
      'tool/generate_windows_icons.dart',
    ], name: 'generate rounded Windows icons');
    await Build.patchFirebaseWindowsCmakeMinVersion();
    final stagedFlutter =
        Platform.environment['NAVO_WINDOWS_STAGE_FLUTTER'] == '1';
    await Build.exec(
      [
        'flutter',
        if (Platform.environment['NAVO_WINDOWS_VERBOSE_BUILD'] == '1')
          '--verbose',
        'build',
        'windows',
        '--no-pub',
        '--release',
        '--dart-define=NAVO_DIRECT_INVOICES=true',
        '--build-name=$version',
        '--build-number=$stamp',
        if (stagedFlutter) '--config-only',
        ...defines,
      ],
      name: stagedFlutter
          ? 'configure Windows release'
          : 'flutter build windows',
    );
    if (stagedFlutter) {
      final buildDir = p.join(
        Build.repoRoot,
        'build',
        'windows',
        arch == Arch.arm64 ? 'arm64' : 'x64',
      );
      final cmakeCommand =
          RegExp(r'^CMAKE_COMMAND:INTERNAL=(.+)$', multiLine: true)
              .firstMatch(
                File(p.join(buildDir, 'CMakeCache.txt')).readAsStringSync(),
              )
              ?.group(1)
              ?.trim();
      if (cmakeCommand == null || cmakeCommand.isEmpty) {
        throw StateError(
          'CMake executable not found in $buildDir/CMakeCache.txt.',
        );
      }
      final backendEnvironment = <String, String>{};
      for (final entry in File(
        p.join(buildDir, 'flutter', 'flutter_backend.env'),
      ).readAsLinesSync()) {
        final separator = entry.indexOf('=');
        if (separator > 0) {
          backendEnvironment[entry.substring(0, separator)] = entry.substring(
            separator + 1,
          );
        }
      }
      final flutterRoot = backendEnvironment['FLUTTER_ROOT'];
      if (flutterRoot == null || flutterRoot.isEmpty) {
        throw StateError(
          'FLUTTER_ROOT missing from generated Flutter configuration.',
        );
      }
      await Build.exec(
        [
          Platform.resolvedExecutable,
          p.join(
            flutterRoot,
            'packages',
            'flutter_tools',
            'bin',
            'tool_backend.dart',
          ),
          arch == Arch.arm64 ? 'windows-arm64' : 'windows-x64',
          'Release',
        ],
        name: 'assemble Flutter assets',
        environment: {
          ...backendEnvironment,
          if (Platform.environment['NAVO_WINDOWS_VERBOSE_BUILD'] == '1')
            'VERBOSE_SCRIPT_LOGGING': 'true',
        },
      );
      await Build.exec([
        cmakeCommand,
        '--build',
        buildDir,
        '--config',
        'Release',
        '--target',
        'INSTALL',
      ], name: 'compile Windows release');
    }

    final candidates = <String>[
      p.join(
        Build.repoRoot,
        'build',
        'windows',
        arch == Arch.arm64 ? 'arm64' : 'x64',
        'runner',
        'Release',
      ),
      p.join(Build.repoRoot, 'build', 'windows', 'x64', 'runner', 'Release'),
      p.join(Build.repoRoot, 'build', 'windows', 'runner', 'Release'),
    ];
    final releaseDir = candidates.firstWhere(
      (path) => Directory(path).existsSync(),
      orElse: () => '',
    );
    if (releaseDir.isEmpty) {
      throw StateError('Expected Windows Release dir under build/windows/');
    }
    if (signRelease) await sign(p.join(releaseDir, 'navo.exe'));

    if (argResults!['portable'] as bool) {
      final zipPath = p.join(Build.distDir, 'navo-$version+$stamp-windows.zip');
      await Build.zipDirectory(sourceDir: releaseDir, zipPath: zipPath);
    }

    if (argResults!['installer'] as bool) {
      final installer = await Build.buildWindowsInnoInstaller(
        releaseDir: releaseDir,
        version: version,
        stamp: stamp,
      );
      if (signRelease) await sign(installer);
    } else {
      print('Skipping Inno installer (--no-installer)');
    }

    print('Windows release directory: $releaseDir');
  }
}
