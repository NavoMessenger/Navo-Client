part of 'setup.dart';

class Build {
  static final String repoRoot = () {
    bool looksLikeRepo(String dir) {
      return File(p.join(dir, 'pubspec.yaml')).existsSync() &&
          File(p.join(dir, 'scripts', 'build-tdjson-android.sh')).existsSync();
    }

    final cwd = p.normalize(Directory.current.path);
    if (looksLikeRepo(cwd)) return cwd;
    if (p.basename(cwd) == 'buildscripts' && looksLikeRepo(p.dirname(cwd))) {
      return p.dirname(cwd);
    }

    final scriptDir = p.dirname(Platform.script.toFilePath());
    if (p.basename(scriptDir) == 'buildscripts' &&
        looksLikeRepo(p.dirname(scriptDir))) {
      return p.dirname(scriptDir);
    }
    if (looksLikeRepo(scriptDir)) return scriptDir;

    return cwd;
  }();

  static String get distDir => p.join(repoRoot, 'dist');

  static String get secretsPath =>
      p.join(repoRoot, 'lib', 'config', 'secrets.dart');

  static const List<BuildItem> androidItems = [
    BuildItem(
      target: Target.android,
      arch: Arch.arm,
      androidAbi: 'armeabi-v7a',
      flutterTargetPlatform: 'android-arm',
    ),
    BuildItem(
      target: Target.android,
      arch: Arch.arm64,
      androidAbi: 'arm64-v8a',
      flutterTargetPlatform: 'android-arm64',
    ),
    BuildItem(
      target: Target.android,
      arch: Arch.amd64,
      androidAbi: 'x86_64',
      flutterTargetPlatform: 'android-x64',
    ),
  ];

  static Future<void> exec(
    List<String> executable, {
    String? name,
    Map<String, String>? environment,
    String? workingDirectory,
    bool runInShell = false,
  }) async {
    if (name != null) print('run $name');
    var command = List<String>.from(executable);
    // Windows CreateProcess cannot launch .bat directly; flutter is flutter.bat.
    if (Platform.isWindows &&
        command.isNotEmpty &&
        (command.first == 'flutter' || command.first.endsWith(r'\flutter'))) {
      command = ['cmd', '/c', resolveFlutterBat(), ...command.sublist(1)];
    }
    print('exec: ${redactedCommand(command).join(' ')}');
    if (environment != null && environment.isNotEmpty) {
      print('env keys: ${environment.keys.join(', ')}');
    }
    final process = await Process.start(
      command.first,
      command.sublist(1),
      environment: environment == null
          ? null
          : {...Platform.environment, ...environment},
      workingDirectory: workingDirectory ?? repoRoot,
      runInShell: runInShell,
    );
    final output = Future.wait([
      process.stdout.forEach(stdout.add),
      process.stderr.forEach(stderr.add),
    ]);
    final exitCode = await process.exitCode;
    await output;
    if (exitCode != 0) {
      throw StateError(
        '${name ?? executable.first} failed with exit code $exitCode',
      );
    }
  }

  /// Resolve `flutter.bat` on Windows (PATH / FLUTTER_ROOT / common installs).
  static String resolveFlutterBat() {
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null && root.isNotEmpty) {
      final bat = p.join(root, 'bin', 'flutter.bat');
      if (File(bat).existsSync()) return bat;
    }
    final pathEnv = Platform.environment['PATH'] ?? '';
    for (final dir in pathEnv.split(';')) {
      if (dir.isEmpty) continue;
      final bat = p.join(dir, 'flutter.bat');
      if (File(bat).existsSync()) return bat;
    }
    final home = Platform.environment['USERPROFILE'] ?? '';
    final local = Platform.environment['LOCALAPPDATA'] ?? '';
    for (final candidate in [
      r'E:\flutter\bin\flutter.bat',
      r'C:\flutter\bin\flutter.bat',
      r'D:\flutter\bin\flutter.bat',
      if (home.isNotEmpty) p.join(home, 'flutter', 'bin', 'flutter.bat'),
      if (local.isNotEmpty) p.join(local, 'flutter', 'bin', 'flutter.bat'),
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return 'flutter';
  }

  static String resolveWindowsPowerShell() {
    // Windows PowerShell 5.1 drops empty environment values when launching
    // children. Git's indexed GIT_CONFIG_VALUE_n entries can intentionally be
    // empty; dropping one invalidates GIT_CONFIG_COUNT for the Flutter tool.
    // Prefer PowerShell 7 where available, preserving the inherited config.
    for (final directory in (Platform.environment['PATH'] ?? '').split(';')) {
      if (directory.isEmpty) continue;
      final executable = p.join(directory, 'pwsh.exe');
      if (File(executable).existsSync()) return executable;
    }
    final programFiles = Platform.environment['ProgramFiles'];
    if (programFiles != null) {
      final executable = p.join(programFiles, 'PowerShell', '7', 'pwsh.exe');
      if (File(executable).existsSync()) return executable;
    }
    return 'powershell.exe';
  }

  static Future<void> execScript(
    String relativeScript, {
    List<String> args = const [],
    String? name,
    Map<String, String>? environment,
  }) async {
    final scriptPath = p.join(repoRoot, relativeScript);
    if (!File(scriptPath).existsSync()) {
      throw StateError('Script not found: $scriptPath');
    }
    // Always invoke via bash so missing +x (common after sync/checkout) does
    // not raise ProcessException: Permission denied.
    // On Windows, CreateProcess can find the System32 WSL shim before PATH.
    final bash = Platform.isWindows
        ? (Platform.environment['NAVO_WINDOWS_GIT_BASH'] ?? 'bash')
        : 'bash';
    await exec(
      [bash, scriptPath, ...args],
      name: name ?? relativeScript,
      environment: environment,
    );
  }

  static Future<String> readAppVersion() async {
    final pubspec = File(p.join(repoRoot, 'pubspec.yaml'));
    final match = RegExp(
      r'^version:\s*([^\s]+)',
      multiLine: true,
    ).firstMatch(await pubspec.readAsString());
    if (match == null) {
      throw StateError('version: not found in pubspec.yaml');
    }
    final raw = match.group(1)!;
    return raw.split('+').first;
  }

  static Future<String> shortGitSha() async {
    final result = await Process.run('git', [
      'rev-parse',
      '--short=7',
      'HEAD',
    ], workingDirectory: repoRoot);
    if (result.exitCode != 0) {
      return 'local';
    }
    final sha = result.stdout.toString().trim();
    return sha.isEmpty ? 'local' : sha;
  }

  static Future<void> ensureSecrets({required bool genSecrets}) async {
    if (genSecrets) {
      final envFile = File(p.join(repoRoot, '.env'));
      if (!envFile.existsSync()) {
        throw StateError(
          '--gen-secrets requires .env at repo root. '
          'See scripts/gen-secrets.sh.',
        );
      }
      await execScript('scripts/gen-secrets.sh', name: 'gen-secrets');
      return;
    }
    if (!File(secretsPath).existsSync()) {
      throw StateError(
        'Missing $secretsPath. Copy lib/config/secrets_example.dart, '
        'or re-run with --gen-secrets (needs .env).',
      );
    }
  }

  static Future<void> flutterPubGet() async {
    await exec(['flutter', 'pub', 'get'], name: 'flutter pub get');
  }

  /// firebase_cpp_sdk_windows still ships `cmake_minimum_required(VERSION 3.1)`,
  /// which is a hard error on VS-bundled CMake 4.x. Patch extracted copies in
  /// place when present (kept across rebuilds that reuse the extract cache).
  static Future<void> patchFirebaseWindowsCmakeMinVersion() async {
    final extractedRoots = [
      p.join(repoRoot, 'build', 'windows', 'x64', 'extracted'),
      p.join(repoRoot, 'build', 'windows', 'arm64', 'extracted'),
      p.join(repoRoot, 'build', 'windows', 'extracted'),
    ];
    for (final root in extractedRoots) {
      final dir = Directory(root);
      if (!dir.existsSync()) continue;
      await for (final entity in dir.list(recursive: true)) {
        if (entity is! File) continue;
        if (p.basename(entity.path) != 'CMakeLists.txt') continue;
        if (!entity.path.contains('firebase_cpp_sdk')) continue;
        final original = await entity.readAsString();
        final updated = original.replaceAll(
          'cmake_minimum_required(VERSION 3.1)',
          'cmake_minimum_required(VERSION 3.22)',
        );
        if (updated != original) {
          await entity.writeAsString(updated);
          print('patched ${p.relative(entity.path, from: repoRoot)}');
        }
      }
    }
  }

  /// Keep Windows builds on the same vendored playback bridge as Android and
  /// Darwin, including the native callbacks expected by the app's Dart code.
  static Future<void> ensureFvpWindowsSources() async {
    if (!Platform.isWindows) return;
    final script = p.join(repoRoot, 'scripts', 'fix-fvp-windows-symlinks.ps1');
    if (!File(script).existsSync()) {
      throw StateError('Missing $script');
    }
    await exec([
      'powershell',
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      script,
    ], name: 'validate fvp windows sources');
  }

  /// Parse repo-root `.env` (KEY=VALUE). Shell env wins over file values.
  static Map<String, String> loadDotEnv() {
    final file = File(p.join(repoRoot, '.env'));
    if (!file.existsSync()) return {};
    final out = <String, String>{};
    for (final raw in file.readAsLinesSync()) {
      var line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('export ')) {
        line = line.substring('export '.length).trim();
      }
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).trim();
      var value = line.substring(eq + 1).trim();
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        value = value.substring(1, value.length - 1);
      }
      if (key.isNotEmpty) {
        out[key] = value;
      }
    }
    return out;
  }

  /// Keys that must never be baked into the app binary via --dart-define.
  static const Set<String> dartDefineDenylist = {
    // Written into secrets.dart / keystore by gen-secrets.sh
    'TELEGRAM_API_ID',
    'TELEGRAM_API_HASH',
    'ANDROID_KEYSTORE_BASE64',
    'ANDROID_KEYSTORE_PASSWORD',
    'ANDROID_KEY_PASSWORD',
    'ANDROID_KEY_ALIAS',
    'ANDROID_RELEASE_CERT_SHA256',
    'NAVO_CLIENT_ENV_B64',
    // Computed by this script (ignore .env placeholders)
    'GIT_COMMIT',
    'CI_BUILD_STAMP',
  };

  static String? resolveBuildVar(String key, Map<String, String> dotEnv) {
    final fromShell = Platform.environment[key];
    if (fromShell != null && fromShell.isNotEmpty) return fromShell;
    final fromFile = dotEnv[key];
    if (fromFile == null || fromFile.isEmpty) return null;
    // Ignore .env.example-style placeholders.
    if (fromFile.startsWith('<') && fromFile.endsWith('>')) return null;
    return fromFile;
  }

  static List<String> dartDefines({
    required String gitCommit,
    required String stamp,
    Map<String, String> overrides = const {},
    Map<String, String>? dotEnv,
  }) {
    final configured = dotEnv ?? loadDotEnv();
    final defines = <String, String>{
      'GIT_COMMIT': gitCommit,
      'CI_BUILD_STAMP': stamp,
    };
    // Every key present in .env is injected (shell overrides file).
    // New keys added to .env are picked up automatically.
    final keys =
        {...configured.keys, 'NAVO_GROK_CLIENT_ID', 'NAVO_KIMI_CLIENT_ID',
          'NAVO_TON_MARKET', 'NAVO_TON_TESTNET_ORIGIN'}
            .where((k) => k != 'NAVO_NVIDIA_API_KEY' && k != 'NAVO_CODEX_CLIENT_ID' &&
                !k.endsWith('_CLIENT_SECRET')).toList()
          ..sort();
    final injected = <String>[];
    for (final key in keys) {
      if (dartDefineDenylist.contains(key) ||
          overrides.containsKey(key) ||
          const [
            'APPLE_',
            'IOS_PROVISIONING_',
            'IOS_CERTIFICATE_',
            'MACOS_CERTIFICATE_',
            'MACOS_APNS_',
            'FIREBASE_',
            'SENTRY_',
            'WINDOWS_CERTIFICATE_',
            'TELEGRAM_',
            'ANDROID_KEY',
          ].any(key.startsWith)) {
        continue;
      }
      final value = resolveBuildVar(key, configured);
      if (value == null) continue;
      defines[key] = value;
      injected.add(key);
    }
    if (injected.isNotEmpty) {
      print('dart-define from .env: ${injected.join(', ')}');
    } else {
      print('dart-define: no injectable keys in .env');
    }
    defines.addAll(overrides);
    defines.remove('NAVO_NVIDIA_API_KEY');
    if (defines['NAVO_TON_MARKET'] == 'true' &&
        !const {'https://ton-testnet.navo.im','https://ton-testnet.navo.im/'}
            .contains(defines['NAVO_TON_TESTNET_ORIGIN'])) {
      throw StateError('NAVO_TON_MARKET requires the Navo TON testnet origin.');
    }
    return [
      for (final entry in defines.entries)
        '--dart-define=${entry.key}=${entry.value}',
    ];
  }

  static Future<void> ensureDistDir() async {
    await Directory(distDir).create(recursive: true);
  }

  static bool overwriteArtifacts = false;
  static void requireUnusedArtifact(String path) {
    if (!overwriteArtifacts && File(path).existsSync()) {
      throw StateError(
        'Artifact already exists: $path. Use --overwrite to replace it.',
      );
    }
  }

  static Future<void> copyFile(String source, String destination) async {
    requireUnusedArtifact(destination);
    final src = File(source);
    if (!src.existsSync()) {
      throw StateError('Source not found: $source');
    }
    await File(destination).parent.create(recursive: true);
    await src.copy(destination);
    print('Copied → $destination');
  }

  /// Minimal `key: value` YAML loader for packaging configs (no nested maps).
  static Map<String, String> loadSimpleYaml(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      throw StateError('Config not found: $path');
    }
    final out = <String, String>{};
    for (final raw in file.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final colon = line.indexOf(':');
      if (colon <= 0) continue;
      final key = line.substring(0, colon).trim();
      var value = line.substring(colon + 1).trim();
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        value = value.substring(1, value.length - 1);
      }
      out[key] = value;
    }
    return out;
  }

  static String? findIscc() {
    final fromPath = _which('ISCC') ?? _which('ISCC.exe');
    if (fromPath != null) return fromPath;
    final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
    for (final candidate in [
      if (localAppData.isNotEmpty)
        p.join(localAppData, 'Programs', 'Inno Setup 6', 'ISCC.exe'),
      r'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
      r'C:\Program Files\Inno Setup 6\ISCC.exe',
      r'C:\Program Files (x86)\Inno Setup 5\ISCC.exe',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  static String? _which(String name) {
    try {
      final result = Process.runSync(
        Platform.isWindows ? 'where.exe' : 'which',
        [name],
        runInShell: Platform.isWindows,
      );
      if (result.exitCode != 0) return null;
      final line = result.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .map((s) => s.trim())
          .firstWhere((s) => s.isNotEmpty, orElse: () => '');
      return line.isEmpty ? null : line;
    } catch (_) {
      return null;
    }
  }

  /// Ensure VC++ 2015–2022 x64 redistributable is available for Inno packaging.
  /// Downloads from Microsoft aka.ms if not already cached under
  /// windows/packaging/exe/vc_redist.x64.exe (gitignored binary).
  static Future<File> ensureWindowsVcRedist() async {
    final dest = File(
      p.join(repoRoot, 'windows', 'packaging', 'exe', 'vc_redist.x64.exe'),
    );
    return downloadCached(
      Uri.parse('https://aka.ms/vs/17/release/vc_redist.x64.exe'),
      dest,
      minimumBytes: 1024 * 1024,
    );
  }

  /// Build an Inno Setup installer from [releaseDir] into [distDir].
  /// Returns the path of the generated setup exe.
  static Future<String> buildWindowsInnoInstaller({
    required String releaseDir,
    required String version,
    required String stamp,
  }) async {
    final iscc = findIscc();
    if (iscc == null) {
      throw StateError(
        'Inno Setup 6 (ISCC.exe) not found. Install from '
        'https://jrsoftware.org/isinfo.php '
        r'(e.g. %LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe or '
        r'C:\Program Files (x86)\Inno Setup 6\ISCC.exe).',
      );
    }

    final configPath = p.join(
      repoRoot,
      'windows',
      'packaging',
      'exe',
      'make_config.yaml',
    );
    final templatePath = p.join(
      repoRoot,
      'windows',
      'packaging',
      'exe',
      'inno_setup.iss',
    );
    final cfg = loadSimpleYaml(configPath);
    final template = await File(templatePath).readAsString();

    final displayName = cfg['display_name'] ?? 'Navo';
    final executableName = cfg['executable_name'] ?? 'navo.exe';
    final appId = cfg['app_id'] ?? 'A7E3C912-4B5D-4F8A-9E2C-1D6F8A0B3C45';
    final publisher = cfg['publisher'] ?? 'Navo';
    final publisherUrl = cfg['publisher_url'] ?? 'https://www.navo.im';
    final privileges = cfg['privileges_required'] ?? 'lowest';
    final createDesktop =
        (cfg['create_desktop_icon'] ?? 'true').toLowerCase() != 'false';

    final iconRel =
        cfg['setup_icon_file'] ?? 'windows/runner/resources/app_icon.ico';
    final chineseRel =
        cfg['chinese_isl'] ?? 'windows/packaging/exe/ChineseSimplified.isl';
    final iconPath = p.normalize(p.join(repoRoot, iconRel));
    final chineseIsl = p.normalize(p.join(repoRoot, chineseRel));
    if (!File(iconPath).existsSync()) {
      throw StateError('Setup icon not found: $iconPath');
    }
    if (!File(chineseIsl).existsSync()) {
      throw StateError('Chinese ISL not found: $chineseIsl');
    }
    if (!File(p.join(releaseDir, executableName)).existsSync()) {
      throw StateError(
        'Release exe not found: ${p.join(releaseDir, executableName)}',
      );
    }

    final vcRedist = await ensureWindowsVcRedist();
    final vcRedistPath = p.normalize(vcRedist.path);
    final vcRedistFilename = p.basename(vcRedistPath);

    await ensureDistDir();
    final outputBase = 'navo-$version+$stamp-windows-setup';
    requireUnusedArtifact(p.join(Build.distDir, '$outputBase.exe'));
    final outputDir = distDir;
    // Template has AppId={{APP_ID}}; Inno needs AppId={{GUID}} (braced).
    final rendered = template
        .replaceAll('{{APP_ID}}', '{{$appId}}')
        .replaceAll('{{APP_VERSION}}', version)
        .replaceAll('{{DISPLAY_NAME}}', displayName)
        .replaceAll('{{PUBLISHER_NAME}}', publisher)
        .replaceAll('{{PUBLISHER_URL}}', publisherUrl)
        .replaceAll('{{EXECUTABLE_NAME}}', executableName)
        .replaceAll('{{OUTPUT_DIR}}', p.normalize(outputDir))
        .replaceAll('{{OUTPUT_BASE_FILENAME}}', outputBase)
        .replaceAll('{{SETUP_ICON_FILE}}', iconPath)
        .replaceAll('{{PRIVILEGES_REQUIRED}}', privileges)
        .replaceAll('{{CHINESE_ISL}}', chineseIsl)
        .replaceAll('{{SOURCE_DIR}}', p.normalize(releaseDir))
        .replaceAll('{{VC_REDIST_PATH}}', vcRedistPath)
        .replaceAll('{{VC_REDIST_FILENAME}}', vcRedistFilename)
        .replaceAll(
          '{{DESKTOP_ICON_FLAGS}}',
          createDesktop ? 'checkedonce' : 'unchecked',
        );

    final innoDir = p.join(repoRoot, 'build', 'windows', 'inno');
    await Directory(innoDir).create(recursive: true);
    final issPath = p.join(innoDir, 'navo_setup.iss');
    await File(issPath).writeAsString(rendered);

    print('run inno setup ($iscc)');
    await exec([iscc, issPath], name: 'ISCC');

    final setupPath = p.join(outputDir, '$outputBase.exe');
    if (!File(setupPath).existsSync()) {
      throw StateError('Expected installer not found: $setupPath');
    }
    print('Installer → $setupPath');
    return setupPath;
  }

  static Future<void> zipDirectory({
    required String sourceDir,
    required String zipPath,
    bool keepParent = false,
  }) async {
    await ensureDistDir();
    requireUnusedArtifact(zipPath);
    final zipFile = File(zipPath);
    if (zipFile.existsSync()) {
      await zipFile.delete();
    }
    if (Platform.isWindows) {
      await exec([
        'powershell',
        '-NoProfile',
        '-Command',
        'Compress-Archive -Path "${sourceDir.replaceAll('/', r'\')}\\*" '
            '-DestinationPath "${zipPath.replaceAll('/', r'\')}" -Force',
      ], name: 'zip');
      return;
    }
    if (keepParent && Platform.isMacOS) {
      await exec([
        'ditto',
        '-c',
        '-k',
        '--keepParent',
        sourceDir,
        zipPath,
      ], name: 'ditto zip');
      return;
    }
    final parent = p.dirname(sourceDir);
    final base = p.basename(sourceDir);
    await exec(
      ['zip', '-qry', zipPath, base],
      name: 'zip',
      workingDirectory: parent,
    );
  }

  static Future<void> checkSessionSymbols(String targetPath) async {
    await execScript(
      'scripts/check-tdjson-session-symbols.sh',
      args: [targetPath],
      name: 'check session symbols',
    );
  }

  static bool macosTdjsonLinked() {
    final pbx = File(
      p.join(repoRoot, 'macos', 'Runner.xcodeproj', 'project.pbxproj'),
    );
    if (!pbx.existsSync()) return false;
    return pbx.readAsStringSync().contains('tdjson/tdjson.framework');
  }

  static Future<void> ensureMacosTdjsonLinked() async {
    if (macosTdjsonLinked()) {
      print('macOS Runner already links tdjson.framework');
      return;
    }
    await exec([
      'ruby',
      p.join(repoRoot, 'macos', 'add_tdjson.rb'),
    ], name: 'link tdjson.framework');
  }

  /// Coarse static archives from [scripts/build-webrtc-apm-macos.sh].
  static const macosWebRtcApmAbslLibs = <String>[
    'libabsl_base.a',
    'libabsl_flags.a',
    'libabsl_container.a',
    'libabsl_debugging.a',
    'libabsl_strings.a',
    'libabsl_crc.a',
    'libabsl_numeric.a',
    'libabsl_profiling.a',
    'libabsl_hash.a',
    'libabsl_synchronization.a',
    'libabsl_time.a',
    'libabsl_types.a',
  ];

  static String get macosWebRtcApmLibDir =>
      p.join(repoRoot, 'macos', 'Runner', 'webrtc-apm', 'lib');

  /// True when vendored static APM + abseil archives are present (no Homebrew
  /// runtime dylibs needed).
  static bool macosWebRtcApmReady() {
    final apm = File(
      p.join(macosWebRtcApmLibDir, 'libwebrtc-audio-processing-2.a'),
    );
    if (!apm.existsSync()) return false;
    for (final name in macosWebRtcApmAbslLibs) {
      if (!File(p.join(macosWebRtcApmLibDir, name)).existsSync()) {
        return false;
      }
    }
    return true;
  }

  /// Ensure static WebRTC APM is on disk and Xcode links it (not Homebrew
  /// libabsl_*.dylib — those crash at launch when Cellar paths change).
  ///
  /// [skipNative]: never rebuild from source; require existing archives.
  static Future<void> ensureMacosWebRtcApm({required bool skipNative}) async {
    if (!macosWebRtcApmReady()) {
      if (skipNative) {
        throw StateError(
          'Missing static WebRTC APM under $macosWebRtcApmLibDir.\n'
          'Homebrew abseil dylibs must NOT be used at runtime.\n'
          'Build once, then re-run with --skip-native:\n'
          '  brew install meson ninja\n'
          '  ./scripts/build-webrtc-apm-macos.sh\n'
          '  ruby macos/add_desktop_sources.rb',
        );
      }
      print(
        'Building vendored static WebRTC APM + abseil '
        '(no Homebrew runtime deps)...',
      );
      await execScript(
        'scripts/build-webrtc-apm-macos.sh',
        name: 'webrtc-apm macos (static abseil)',
      );
      if (!macosWebRtcApmReady()) {
        throw StateError(
          'WebRTC APM build finished but archives still missing under '
          '$macosWebRtcApmLibDir',
        );
      }
    } else {
      print('macOS WebRTC APM static libs already present');
    }

    // Always re-apply Xcode flags so stale pkg-config / Homebrew absl links
    // cannot sneak back into OTHER_LDFLAGS.
    await exec([
      'ruby',
      p.join(repoRoot, 'macos', 'add_desktop_sources.rb'),
    ], name: 'link desktop sources + static webrtc-apm');
  }

  /// DMG distribution (outside App Store) should use Developer ID Application.
  static Future<({String identity, bool developerId})> resolveMacosSigning({
    required bool adHoc,
    bool requireDeveloperId = false,
    Set<String>? profileCertificateHashes,
  }) async {
    if (adHoc) {
      return (identity: '-', developerId: false);
    }

    final result = await Process.run('security', [
      'find-identity',
      '-v',
      '-p',
      'codesigning',
    ]);
    final out = '${result.stdout}\n${result.stderr}';
    final hasIdentity = RegExp(r'\d+\)\s+[0-9A-F]{40}\s+"').hasMatch(out);
    if (!hasIdentity) {
      throw StateError(
        'No Apple codesigning identity in this Keychain.\n'
        'For direct DMG distribution (not App Store), create a '
        'Developer ID Application certificate:\n'
        '  1. developer.apple.com → Certificates → Developer ID Application\n'
        '     (or Xcode → Settings → Accounts → Manage Certificates)\n'
        '  2. Confirm DEVELOPMENT_TEAM in '
        'macos/Runner/Configs/AppInfo.xcconfig (4CBQ2935LX)\n'
        '  3. Re-run: dart run setup.dart macos --skip-native\n'
        'Local-only without a cert: add --ad-hoc',
      );
    }
    final developerIdMatches = RegExp(
      r'\d+\)\s+([0-9A-F]{40})\s+"(Developer ID Application[^"]*)"',
    ).allMatches(out);
    for (final match in developerIdMatches) {
      final hash = match.group(1)!;
      if (profileCertificateHashes != null &&
          !profileCertificateHashes.contains(hash)) {
        continue;
      }
      print('Using Developer ID Application (DMG / direct distribution)');
      return (
        identity: profileCertificateHashes == null ? match.group(2)! : hash,
        developerId: true,
      );
    }
    if (profileCertificateHashes != null) {
      throw StateError(
        'The APNs profile does not match an installed Developer ID '
        'Application signing identity.',
      );
    }
    if (requireDeveloperId) {
      throw StateError(
        'Developer ID Application certificate is required for --notarize, '
        'but none was found in the login Keychain.\n'
        'Install/create it in Xcode → Settings → Accounts → Manage '
        'Certificates, then verify with:\n'
        '  security find-identity -v -p codesigning',
      );
    }
    print(
      'WARNING: No Developer ID Application cert found. '
      'Building with Apple Development — Gatekeeper will block this DMG on '
      'other Macs. For public DMG distribution, install Developer ID Application.',
    );
    return (identity: 'Apple Development', developerId: false);
  }

  static String readMacosDevelopmentTeam() =>
      macosAppInfoSetting('DEVELOPMENT_TEAM') ?? '4CBQ2935LX';

  static String? macosAppInfoSetting(String key) {
    final file = File(
      p.join(repoRoot, 'macos', 'Runner', 'Configs', 'AppInfo.xcconfig'),
    );
    if (!file.existsSync()) return null;
    final match = RegExp(
      '^$key\\s*=\\s*(\\S+)',
      multiLine: true,
    ).firstMatch(file.readAsStringSync());
    return match?.group(1);
  }

  static Future<Set<String>> validateMacosPushProfile(
    File profile, {
    required String team,
    required String bundleId,
  }) async {
    final scratch = await Directory.systemTemp.createTemp('navo-apns-profile-');
    try {
      final decoded = p.join(scratch.path, 'profile.plist');
      final cms = await Process.run('security', [
        'cms',
        '-D',
        '-i',
        profile.path,
        '-o',
        decoded,
      ]);
      if (cms.exitCode != 0) {
        throw StateError('Unable to decode the Developer ID APNs profile.');
      }
      Future<String?> read(String key, {String format = 'raw'}) async {
        final result = await Process.run('plutil', [
          '-extract',
          key,
          format,
          '-o',
          '-',
          decoded,
        ]);
        return result.exitCode == 0 ? result.stdout.toString().trim() : null;
      }

      if (await read('ProvisionsAllDevices') != 'true' ||
          await read(r'Entitlements.com\.apple\.developer\.aps-environment') !=
              'production' ||
          await read(r'Entitlements.com\.apple\.application-identifier') !=
              '$team.$bundleId') {
        throw StateError(
          'APNs requires a Developer ID distribution profile with '
          'production push for the configured macOS app ID.',
        );
      }
      final expiry = DateTime.tryParse(await read('ExpirationDate') ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now())) {
        throw StateError('The Developer ID APNs profile has expired.');
      }
      final certificates = await read('DeveloperCertificates', format: 'xml1');
      final hashes = <String>{};
      final certificate = File(p.join(scratch.path, 'certificate.der'));
      for (final match in RegExp(
        r'<data>([^<]+)</data>',
      ).allMatches(certificates ?? '')) {
        await certificate.writeAsBytes(
          base64Decode(match.group(1)!.replaceAll(RegExp(r'\s'), '')),
        );
        // Keychain's signing identity selector uses the certificate SHA-1.
        final digest = await Process.run('openssl', [
          'dgst',
          '-sha1',
          '-r',
          certificate.path,
        ]);
        if (digest.exitCode != 0) {
          throw StateError('Unable to check an APNs profile certificate.');
        }
        hashes.add(digest.stdout.toString().split(' ').first.toUpperCase());
      }
      if (hashes.isEmpty) {
        throw StateError(
          'The APNs profile does not contain signing certificates.',
        );
      }
      return hashes;
    } finally {
      await scratch.delete(recursive: true);
    }
  }

  /// Create a compressed UDZO DMG containing the .app (+ Applications symlink).
  static Future<void> createDmg({
    required String appPath,
    required String dmgPath,
    required String volumeName,
  }) async {
    requireUnusedArtifact(dmgPath);
    await ensureDistDir();
    final dmg = File(dmgPath);
    if (dmg.existsSync()) {
      await dmg.delete();
    }
    final staging = await Directory.systemTemp.createTemp('navo-dmg-');
    try {
      final appName = p.basename(appPath);
      await exec([
        'cp',
        '-R',
        appPath,
        p.join(staging.path, appName),
      ], name: 'stage .app for dmg');
      await exec([
        'ln',
        '-s',
        '/Applications',
        p.join(staging.path, 'Applications'),
      ], name: 'Applications symlink');
      await exec([
        'hdiutil',
        'create',
        '-volname',
        volumeName,
        '-srcfolder',
        staging.path,
        '-ov',
        '-format',
        'UDZO',
        dmgPath,
      ], name: 'hdiutil create dmg');
      print('DMG → $dmgPath');
    } finally {
      if (staging.existsSync()) {
        await staging.delete(recursive: true);
      }
    }
  }

  static Future<ProcessResult> runCapture(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    print('exec: ${([executable, ...arguments]).join(' ')}');
    return Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory ?? repoRoot,
    );
  }

  static Future<void> requireArm64(String path, {required String label}) async {
    if (!File(path).existsSync()) {
      throw StateError('Missing $label: $path');
    }
    final result = await runCapture('lipo', ['-archs', path]);
    final archs = result.stdout.toString().trim();
    if (result.exitCode != 0 ||
        !archs.split(RegExp(r'\s+')).contains('arm64')) {
      throw StateError(
        '$label must contain arm64, but lipo reported '
        '${archs.isEmpty ? result.stderr.toString().trim() : archs}: $path',
      );
    }
    print('arm64 OK: $label ($archs)');
  }

  static Future<void> validateMacosNativeArm64({
    required bool withNtgcalls,
  }) async {
    await requireArm64(
      p.join(
        repoRoot,
        'macos',
        'tdjson',
        'tdjson.framework',
        'Versions',
        'A',
        'tdjson',
      ),
      label: 'TDLib',
    );
    if (withNtgcalls) {
      await requireArm64(
        p.join(
          repoRoot,
          'macos',
          'Runner',
          'ntgcalls',
          'lib',
          'libntgcalls.dylib',
        ),
        label: 'ntgcalls',
      );
    }
    final apmDir = Directory(macosWebRtcApmLibDir);
    final archives =
        apmDir
            .listSync()
            .whereType<File>()
            .where((file) => file.path.endsWith('.a'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    if (archives.isEmpty) {
      throw StateError('No WebRTC APM archives found in $macosWebRtcApmLibDir');
    }
    for (final archive in archives) {
      await requireArm64(
        archive.path,
        label: 'WebRTC APM ${p.basename(archive.path)}',
      );
    }
  }

  static Future<void> validateMacosAppArm64(String appPath) async {
    final executable = p.join(appPath, 'Contents', 'MacOS', 'Navo');
    await requireArm64(executable, label: 'Navo executable');
    final files = Directory(
      appPath,
    ).listSync(recursive: true).whereType<File>();
    for (final file in files) {
      final kind = await Process.run('file', ['-b', file.path]);
      if (kind.exitCode == 0 && kind.stdout.toString().contains('Mach-O')) {
        await requireArm64(
          file.path,
          label: p.relative(file.path, from: appPath),
        );
      }
    }
  }

  static Future<void> verifyDirectDistributionApp(
    String appPath, {
    required bool apnsEnabled,
  }) async {
    await exec([
      'codesign',
      '--verify',
      '--deep',
      '--strict',
      '--verbose=2',
      appPath,
    ], name: 'verify app signatures');
    final entitlements = await runCapture('codesign', [
      '-d',
      '--entitlements',
      ':-',
      appPath,
    ]);
    final entitlementText = '${entitlements.stdout}\n${entitlements.stderr}';
    if (entitlements.exitCode != 0) {
      throw StateError('Unable to inspect signed app entitlements.');
    }
    for (final forbidden in ['aps-environment', 'keychain-access-groups']) {
      if (entitlementText.contains('<key>$forbidden</key>')) {
        throw StateError(
          'Direct-distribution app contains forbidden entitlement: $forbidden',
        );
      }
    }
    const apsKey = '<key>com.apple.developer.aps-environment</key>';
    final productionPush = RegExp(
      '$apsKey\\s*<string>production</string>',
    ).hasMatch(entitlementText);
    final embeddedProfile = File(
      p.join(appPath, 'Contents', 'embedded.provisionprofile'),
    ).existsSync();
    if (productionPush != apnsEnabled ||
        embeddedProfile != apnsEnabled ||
        (!apnsEnabled && entitlementText.contains(apsKey))) {
      throw StateError('Signed app does not match its APNs provisioning mode.');
    }
    final signature = await runCapture('codesign', ['-d', '-vvv', appPath]);
    final signatureText = '${signature.stdout}\n${signature.stderr}';
    if (!signatureText.contains('runtime')) {
      throw StateError('Hardened Runtime is missing from the signed app.');
    }
  }

  static Future<void> signDmg(String dmgPath, String identity) async {
    await exec([
      'codesign',
      '--force',
      '--timestamp',
      '--sign',
      identity,
      dmgPath,
    ], name: 'sign dmg');
    await exec([
      'codesign',
      '--verify',
      '--strict',
      '--verbose=2',
      dmgPath,
    ], name: 'verify dmg signature');
  }

  static Future<void> notarizeDmg({
    required String dmgPath,
    required String profile,
  }) async {
    final result = await runCapture('xcrun', [
      'notarytool',
      'submit',
      dmgPath,
      '--keychain-profile',
      profile,
      '--output-format',
      'json',
    ]);
    Map<String, dynamic>? response;
    try {
      response = jsonDecode(result.stdout.toString()) as Map<String, dynamic>;
    } catch (_) {
      // The remediation below is more useful than a JSON parsing exception.
    }
    var id = response?['id']?.toString();
    if (id == null || id.isEmpty) {
      stderr.writeln(result.stdout);
      stderr.writeln(result.stderr);
      // notarytool has occasionally terminated locally after the upload was
      // accepted (for example exit 138), leaving no JSON on stdout. Recover
      // the newest in-progress submission with the same artifact name before
      // deciding that the upload failed; this prevents duplicate submissions.
      final history = await runCapture('xcrun', [
        'notarytool',
        'history',
        '--keychain-profile',
        profile,
        '--output-format',
        'json',
      ]);
      try {
        final historyJson =
            jsonDecode(history.stdout.toString()) as Map<String, dynamic>;
        final matches =
            (historyJson['history'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .where(
                  (item) =>
                      item['name']?.toString() == p.basename(dmgPath) &&
                      item['status']?.toString() == 'In Progress',
                )
                .toList()
              ..sort(
                (a, b) => b['createdDate'].toString().compareTo(
                  a['createdDate'].toString(),
                ),
              );
        if (matches.isNotEmpty) {
          id = matches.first['id']?.toString();
          print(
            'Recovered notarization submission from history '
            '(submission ID: $id)',
          );
        }
      } catch (_) {
        // Fall through to the actionable submission error below.
      }
    }
    if (id == null || id.isEmpty) {
      throw StateError('Unable to submit DMG for notarization.');
    }
    print('Notarization submitted (submission ID: $id)');

    // notarytool submit --wait uses a relatively short wait timeout and can
    // return before Apple reaches a terminal state. Keep the submission ID,
    // then wait explicitly for up to 30 minutes so an in-progress submission
    // is not incorrectly reported as rejected.
    final wait = await runCapture('xcrun', [
      'notarytool',
      'wait',
      id,
      '--keychain-profile',
      profile,
      '--timeout',
      '30m',
      '--output-format',
      'json',
    ]);
    Map<String, dynamic>? completed;
    try {
      completed = jsonDecode(wait.stdout.toString()) as Map<String, dynamic>;
    } catch (_) {
      // Failure output and remediation are printed below.
    }
    final status = completed?['status']?.toString();
    if (wait.exitCode != 0 || status != 'Accepted') {
      stderr.writeln(wait.stdout);
      stderr.writeln(wait.stderr);
      stderr.writeln('Notarization submission ID: $id');
      if (status != 'In Progress') {
        final log = await runCapture('xcrun', [
          'notarytool',
          'log',
          id,
          '--keychain-profile',
          profile,
        ]);
        stderr.writeln(log.stdout);
        stderr.writeln(log.stderr);
      }
      throw StateError(
        'Notarization was not Accepted${status == null ? '' : ' (status: $status)'}.\n'
        'If profile "$profile" is missing, create it with:\n'
        '  xcrun notarytool store-credentials "$profile" '
        '--apple-id "APPLE_ID邮箱" --team-id "${readMacosDevelopmentTeam()}" '
        '--password "Apple专用密码"',
      );
    }
    print('Notarization Accepted (submission ID: $id)');
    await exec(['xcrun', 'stapler', 'staple', dmgPath], name: 'staple dmg');
    await exec([
      'xcrun',
      'stapler',
      'validate',
      dmgPath,
    ], name: 'validate stapled ticket');
    await exec([
      'spctl',
      '--assess',
      '--type',
      'open',
      '--context',
      'context:primary-signature',
      '--verbose=4',
      dmgPath,
    ], name: 'Gatekeeper assess dmg');
  }

  static Future<void> validateNotaryProfile(String profile) async {
    final result = await runCapture('xcrun', [
      'notarytool',
      'history',
      '--keychain-profile',
      profile,
      '--output-format',
      'json',
    ]);
    if (result.exitCode != 0) {
      throw StateError(
        'Unable to use notarytool Keychain profile "$profile".\n'
        '${result.stderr.toString().trim()}\n'
        'Create or replace it with:\n'
        '  xcrun notarytool store-credentials "$profile" '
        '--apple-id "APPLE_ID邮箱" --team-id "${readMacosDevelopmentTeam()}" '
        '--password "Apple专用密码"',
      );
    }
    print('Notary Keychain profile OK: $profile');
  }

  static Future<String> writeSha256(String artifactPath) async {
    final result = await runCapture('/usr/bin/shasum', [
      '-a',
      '256',
      artifactPath,
    ]);
    if (result.exitCode != 0) {
      throw StateError('SHA-256 failed: ${result.stderr}');
    }
    final hash = result.stdout.toString().trim().split(RegExp(r'\s+')).first;
    final checksumPath = '$artifactPath.sha256';
    await File(
      checksumPath,
    ).writeAsString('$hash  ${p.basename(artifactPath)}\n');
    print('SHA-256 → $checksumPath');
    return checksumPath;
  }

  static Future<Arch> detectHostArch() async {
    if (Platform.isWindows) {
      final hostArch = Platform.environment['PROCESSOR_ARCHITECTURE']
          ?.toUpperCase();
      if (hostArch == 'ARM64') {
        return Arch.arm64;
      }
      return Arch.amd64;
    }
    if (Platform.isMacOS || Platform.isLinux) {
      final result = await Process.run('uname', ['-m']);
      final machine = result.stdout.toString().trim();
      if (machine == 'arm64' || machine == 'aarch64') {
        return Arch.arm64;
      }
      return Arch.amd64;
    }
    throw StateError('Cannot detect host architecture');
  }

  static Arch parseDesktopArch(String? archName) {
    if (archName == null) {
      throw StateError('archName is null');
    }
    final matched = Arch.values.where((e) => e.name == archName).toList();
    if (matched.isEmpty || matched.first == Arch.arm) {
      throw UsageException('Invalid --arch "$archName"', 'Valid: amd64, arm64');
    }
    return matched.first;
  }
}
