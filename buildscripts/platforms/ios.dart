part of '../setup.dart';

class IosCommand extends PlatformBuildCommand {
  IosCommand() {
    argParser.addFlag(
      'with-ntgcalls',
      defaultsTo: true,
      help:
          'Build iOS ntgcalls (call media) before packaging: prepares '
          'libwebrtc, Boost (header-only), OpenH264 and FFmpeg, then builds '
          'ntgcalls into ios/Runner/ntgcalls. This is required for real '
          'voice/video calls on iOS. '
          'Use --no-with-ntgcalls to skip.',
    );
    argParser.addFlag(
      'webrtc-from-source',
      help:
          'Compile libwebrtc iOS from source via scripts/build-webrtc-ios.sh '
          '--from-source (several hours + tens of GB of disk). Default uses '
          'the official pytgcalls/webrtc-build prebuilt release archive.',
    );
  }

  @override
  Target get target => Target.ios;

  Future<void> buildNative() async {
    await Build.execScript('scripts/build-tdjson-ios.sh', name: 'tdjson ios');
    await Build.checkSessionSymbols(
      p.join(Build.repoRoot, 'ios', 'tdjson', 'tdjson.xcframework'),
    );
  }

  Future<void> buildCallMedia() async {
    String root(String name) => p.join(Build.repoRoot, '.tdlib-build', name);
    final fromSource = argResults!['webrtc-from-source'] as bool;
    await Build.execScript(
      'scripts/build-webrtc-ios.sh',
      args: [if (fromSource) '--from-source'],
      name: 'libwebrtc ios',
    );
    await Build.execScript('scripts/build-boost-ios.sh', name: 'boost ios');
    await Build.execScript(
      'scripts/build-openh264-ios.sh',
      name: 'openh264 ios',
    );
    await Build.execScript('scripts/build-ffmpeg-ios.sh', name: 'ffmpeg ios');
    await Build.execScript(
      'scripts/build-ntgcalls-ios.sh',
      name: 'ntgcalls ios',
      environment: {
        'NAVO_WEBRTC_ROOT': root('webrtc-ios'),
        'NAVO_BOOST_ROOT': root('boost-ios'),
        'NAVO_OPENH264_ROOT': root('openh264-ios'),
        'NAVO_FFMPEG_ROOT': root('ffmpeg-ios'),
      },
    );
  }

  @override
  Future<void> run() async {
    await preflight();
    print('Repo root: ${Build.repoRoot}');
    if (outMode == 'native' && genSecrets) {
      await Build.ensureSecrets(genSecrets: true);
    }

    if (!skipNative) {
      await buildNative();
    } else {
      print('Skipping native TDLib build (--skip-native)');
      final xc = p.join(Build.repoRoot, 'ios', 'tdjson', 'tdjson.xcframework');
      if (!Directory(xc).existsSync()) {
        throw StateError('Missing $xc. Remove --skip-native.');
      }
    }

    final withNtgcalls = argResults!['with-ntgcalls'] as bool;
    if (withNtgcalls) {
      if (skipNative) {
        print(
          'Skipping libwebrtc + ntgcalls build (--skip-native); reusing '
          'existing ios/Runner/ntgcalls artifacts',
        );
        final lib = p.join(
          Build.repoRoot,
          'ios',
          'Runner',
          'ntgcalls',
          'lib',
          'libntgcalls.a',
        );
        if (!File(lib).existsSync()) {
          print('NOTE: no $lib found; CallMedia will be stubbed.');
        }
      } else {
        await buildCallMedia();
      }
    } else {
      print('Skipping ntgcalls iOS build (--no-with-ntgcalls)');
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
    await Build.execScript(
      'scripts/build-ios-appstore.sh',
      args: ['--build-name=$version', '--build-number=$stamp', ...defines],
      name: 'ios appstore ipa',
    );

    final ipaDir = Directory(
      p.join(Build.repoRoot, 'build', 'ios', 'ipa-appstore'),
    );
    final ipas = ipaDir.existsSync()
        ? ipaDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.ipa'))
              .toList()
        : <File>[];
    if (ipas.isEmpty) {
      // Fallback: flutter's default ipa output
      final fallback = Directory(p.join(Build.repoRoot, 'build', 'ios', 'ipa'));
      if (fallback.existsSync()) {
        ipas.addAll(
          fallback.listSync().whereType<File>().where(
            (f) => f.path.endsWith('.ipa'),
          ),
        );
      }
    }
    if (ipas.isEmpty) {
      throw StateError(
        'No IPA found under build/ios/ipa-appstore or build/ios/ipa',
      );
    }
    ipas.sort((a, b) => a.path.compareTo(b.path));
    await Build.ensureDistDir();
    final dest = p.join(Build.distDir, 'navo-$version+$stamp-ios.ipa');
    await Build.copyFile(ipas.last.path, dest);
    print('Done. Artifacts under ${Build.distDir}');
  }
}
