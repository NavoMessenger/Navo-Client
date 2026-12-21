part of '../setup.dart';

class AndroidCommand extends PlatformBuildCommand {
  static const playDartDefines = {
    'STORE_CHANNEL': 'play',
    'NAVO_PLUS_PLAY_BILLING': 'true',
  };
  AndroidCommand() {
    argParser.addOption(
      'arch',
      valueHelp: 'arm,arm64,amd64',
      help:
          'Android ABI filter. Omit to build arm + arm64 '
          '(matches release CI).',
    );
    argParser.addFlag('aab', help: 'Also build an Android App Bundle (.aab)');
    argParser.addFlag(
      'aab-only',
      negatable: false,
      help: 'Build an Android App Bundle without building APKs.',
    );
  }

  @override
  Target get target => Target.android;

  List<BuildItem> resolveItems() {
    final archName = argResults!['arch'] as String?;
    if (archName == null) {
      return Build.androidItems
          .where((e) => e.arch == Arch.arm || e.arch == Arch.arm64)
          .toList();
    }
    final arch = Arch.values.where((e) => e.name == archName).toList();
    if (arch.isEmpty) {
      throw UsageException(
        'Invalid --arch "$archName"',
        'Valid: arm, arm64, amd64',
      );
    }
    final items = Build.androidItems
        .where((e) => e.arch == arch.first)
        .toList();
    if (items.isEmpty) {
      throw UsageException('Unsupported arch', 'Valid: arm, arm64, amd64');
    }
    return items;
  }

  Future<void> buildNative(List<BuildItem> items) async {
    // Both scripts accept multiple ABIs. Prepare TDLib host tools only once.
    final abis = items.map((item) => item.androidAbi!).toList();
    await Build.execScript(
      'scripts/build-openssl-android.sh',
      args: abis,
      name: 'openssl ${abis.join(', ')}',
    );
    await Build.execScript(
      'scripts/build-tdjson-android.sh',
      args: abis,
      name: 'tdjson ${abis.join(', ')}',
    );
    for (final abi in abis) {
      final so = p.join(
        Build.repoRoot,
        'android',
        'app',
        'src',
        'main',
        'jniLibs',
        abi,
        'libtdjson.so',
      );
      if (!File(so).existsSync()) {
        throw StateError('Expected $so after native build');
      }
      await Build.checkSessionSymbols(so);
    }
  }

  Future<void> buildApp(List<BuildItem> items) async {
    assertCanBuildApp();
    final version = await Build.readAppVersion();
    final stamp = buildNumber;
    final sha = await Build.shortGitSha();
    final defines = Build.dartDefines(
      gitCommit: sha,
      stamp: stamp,
      overrides: playDartDefines,
    );
    final platforms = items
        .map((e) => e.flutterTargetPlatform!)
        .toList()
        .join(',');

    await Build.flutterPubGet();
    final aabOnly = argResults!['aab-only'] as bool;
    if (!aabOnly) {
      await Build.exec([
        'flutter',
        'build',
        'apk',
        '--no-pub',
        '--release',
        '--dart-define=NAVO_DIRECT_INVOICES=true',
        '--split-per-abi',
        '--target-platform',
        platforms,
        '--build-name=$version',
        '--build-number=$stamp',
        ...defines,
      ], name: 'flutter build apk');

      await Build.ensureDistDir();
      for (final item in items) {
        final abi = item.androidAbi!;
        final src = p.join(
          Build.repoRoot,
          'build',
          'app',
          'outputs',
          'flutter-apk',
          'app-$abi-release.apk',
        );
        final dest = p.join(
          Build.distDir,
          'navo-$version+$stamp-$abi-release.apk',
        );
        await Build.copyFile(src, dest);
      }
    }

    if (aabOnly || (argResults!['aab'] as bool)) {
      final bundleAbis = items.map((item) => item.androidAbi!).join(',');
      await Build.exec([
        'flutter',
        'build',
        'appbundle',
        '--no-pub',
        '--release',
        '--target-platform',
        platforms,
        '--android-project-arg=navo-bundle-abis=$bundleAbis',
        '--build-name=$version',
        '--build-number=$stamp',
        ...defines,
      ], name: 'flutter build appbundle');
      final aabSrc = p.join(
        Build.repoRoot,
        'build',
        'app',
        'outputs',
        'bundle',
        'release',
        'app-release.aab',
      );
      final aabDest = p.join(Build.distDir, 'navo-$version+$stamp-release.aab');
      await Build.copyFile(aabSrc, aabDest);
    }
  }

  @override
  Future<void> run() async {
    final items = resolveItems();
    await preflight();
    print('Android targets: ${items.map((e) => e.androidAbi).join(', ')}');
    print('Repo root: ${Build.repoRoot}');

    if (!skipNative) {
      await Build.execScript(
        'scripts/build-ntgcalls-android.sh',
        name: 'patched Android call media',
      );
    }

    if (outMode == 'native' && genSecrets) {
      await Build.ensureSecrets(genSecrets: true);
    }

    if (!skipNative) {
      await buildNative(items);
    } else {
      print('Skipping native TDLib build (--skip-native)');
      for (final item in items) {
        final so = p.join(
          Build.repoRoot,
          'android',
          'app',
          'src',
          'main',
          'jniLibs',
          item.androidAbi!,
          'libtdjson.so',
        );
        if (!File(so).existsSync()) {
          throw StateError(
            'Missing $so. Remove --skip-native or build with --out native.',
          );
        }
      }
    }

    if (outMode == 'native') {
      print('Native-only build finished.');
      return;
    }

    await buildApp(items);
    print('Done. Artifacts under ${Build.distDir}');
  }
}
