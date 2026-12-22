part of '../setup.dart';

class MacosCommand extends PlatformBuildCommand {
  MacosCommand() {
    argParser.addOption(
      'arch',
      valueHelp: 'amd64,arm64',
      help: 'Target CPU (default: host). Flutter macOS builds host arch only.',
    );
    argParser.addFlag(
      'with-ntgcalls',
      defaultsTo: true,
      help:
          'Fetch prebuilt ntgcalls shared libs (call media) into '
          'macos/Runner/ntgcalls before Flutter build. Use --no-with-ntgcalls '
          'to skip.',
    );
    argParser.addFlag(
      'reuse-ntgcalls',
      negatable: false,
      help: 'Use the existing macOS ntgcalls build without rebuilding it.',
    );
    argParser.addFlag(
      'ad-hoc',
      help:
          'Local DMG without Apple cert (FLUTTER_XCODE_* + AdHoc.entitlements, '
          'sandbox off). Not for public distribution.',
    );
    argParser.addFlag('zip', help: 'Also write a .zip next to the DMG');
    argParser.addOption(
      'app-store-profile',
      valueHelp: 'path to .provisionprofile',
      help: 'Build a signed Mac App Store installer package.',
    );
    argParser.addOption(
      'apns-profile',
      valueHelp: 'path to .provisionprofile',
      help: 'Enable production APNs in the DMG using a Developer ID profile.',
    );
    argParser.addFlag(
      'notarize',
      help:
          'Submit the Developer ID-signed DMG to Apple, staple, and verify it.',
    );
    argParser.addOption(
      'notary-profile',
      defaultsTo: 'navo-notary',
      valueHelp: 'keychain profile',
      help: 'notarytool Keychain profile created by store-credentials.',
    );
  }

  @override
  Target get target => Target.macos;

  Future<Arch> resolveArch() async {
    final archName = argResults!['arch'] as String?;
    if (archName != null) {
      return Build.parseDesktopArch(archName);
    }
    return Build.detectHostArch();
  }

  Future<void> buildNative() async {
    await Build.execScript(
      'scripts/build-tdjson-macos.sh',
      name: 'tdjson macos',
    );
    await Build.ensureMacosTdjsonLinked();
    await Build.checkSessionSymbols(
      p.join(Build.repoRoot, 'macos', 'tdjson', 'tdjson.framework'),
    );
  }

  @override
  Future<void> run() async {
    print('Repo root: ${Build.repoRoot}');
    final arch = await resolveArch();
    print('macOS arch: ${arch.name}');
    final adHoc = argResults!['ad-hoc'] as bool;
    final withNtgcalls = argResults!['with-ntgcalls'] as bool;
    final reuseNtgcalls = argResults!['reuse-ntgcalls'] as bool;
    if (reuseNtgcalls && (!withNtgcalls || outMode != 'app')) {
      throw UsageException(
        '--reuse-ntgcalls requires an app build with ntgcalls enabled.',
        usage,
      );
    }
    final pushProfilePath = argResults!['apns-profile'] as String?;
    final pushProfile = pushProfilePath == null ? null : File(pushProfilePath);
    final notarize = argResults!['notarize'] as bool;
    final storeProfile = argResults!['app-store-profile'] as String?;
    if (storeProfile != null &&
        (outMode != 'app' ||
            adHoc ||
            notarize ||
            pushProfile != null ||
            (argResults!['zip'] as bool))) {
      throw UsageException(
        '--app-store-profile requires an app build without DMG options.',
        usage,
      );
    }
    final notaryProfile = (argResults!['notary-profile'] as String).trim();
    if (adHoc && notarize) {
      throw UsageException(
        '--ad-hoc and --notarize cannot be used together.',
        usage,
      );
    }
    if (notarize && notaryProfile.isEmpty) {
      throw UsageException('--notary-profile cannot be empty.', usage);
    }
    if (pushProfile != null && (adHoc || outMode != 'app')) {
      throw UsageException(
        '--apns-profile requires a Developer ID DMG.',
        usage,
      );
    }
    if (arch != Arch.arm64) {
      throw StateError(
        'macOS direct distribution currently supports arm64 only. '
        'Run on Apple Silicon with --arch=arm64.',
      );
    }
    await preflight();
    if (outMode == 'app' && arch != await Build.detectHostArch()) {
      throw StateError(
        'Flutter cannot cross-build macOS apps for ${arch.name}.',
      );
    }
    final team = Build.readMacosDevelopmentTeam();
    final bundleId = Build.macosAppInfoSetting('PRODUCT_BUNDLE_IDENTIFIER');
    ({String identity, bool developerId})? signing;
    if (outMode == 'app' && storeProfile == null) {
      signing = await Build.resolveMacosSigning(
        adHoc: adHoc,
        requireDeveloperId: notarize || pushProfile != null,
        profileCertificateHashes: pushProfile == null
            ? null
            : await Build.validateMacosPushProfile(
                pushProfile,
                team: team,
                bundleId:
                    bundleId ??
                    (throw StateError('Missing macOS bundle identifier.')),
              ),
      );
      if (notarize) await Build.validateNotaryProfile(notaryProfile);
    }

    if (outMode == 'native' && genSecrets) {
      await Build.ensureSecrets(genSecrets: true);
    }

    if (!skipNative) {
      await buildNative();
    } else {
      print('Skipping native TDLib build (--skip-native)');
      final fw = p.join(Build.repoRoot, 'macos', 'tdjson', 'tdjson.framework');
      if (!Directory(fw).existsSync()) {
        throw StateError('Missing $fw. Remove --skip-native.');
      }
      await Build.ensureMacosTdjsonLinked();
    }

    if (withNtgcalls && !reuseNtgcalls) {
      await Build.execScript(
        'scripts/fetch-ntgcalls-desktop.sh',
        args: ['macos'],
        name: 'fetch ntgcalls',
      );
    }

    if (outMode == 'native') {
      print('Native-only build finished.');
      return;
    }

    // Static APM + abseil before Flutter link — avoids LC_LOAD_DYLIB to
    // /opt/homebrew/.../libabsl_*.dylib (launch crash when Cellar moves).
    await Build.ensureMacosWebRtcApm(skipNative: skipNative);
    await Build.validateMacosNativeArm64(withNtgcalls: withNtgcalls);

    assertCanBuildApp();
    final alsoZip = argResults!['zip'] as bool;

    // pbxproj target settings override xcconfig; Flutter forwards FLUTTER_XCODE_*
    // as xcodebuild KEY=VALUE (highest precedence).
    // Release defaults to universal; ntgcalls / webrtc-apm are host-arch only.
    final excludeArch = arch == Arch.arm64 ? 'x86_64' : 'arm64';
    final xcodeEnv = <String, String>{
      'FLUTTER_XCODE_EXCLUDED_ARCHS': excludeArch,
      'FLUTTER_XCODE_ONLY_ACTIVE_ARCH': 'YES',
    };
    print('Excluding arch $excludeArch (native call libs are host-arch only)');
    if (adHoc) {
      print(
        'Ad-hoc macOS DMG: FLUTTER_XCODE_* → identity=- + AdHoc.entitlements '
        '(sandbox off)',
      );
      xcodeEnv.addAll({
        'FLUTTER_XCODE_CODE_SIGN_IDENTITY': '-',
        'FLUTTER_XCODE_CODE_SIGN_STYLE': 'Manual',
        'FLUTTER_XCODE_DEVELOPMENT_TEAM': '',
        'FLUTTER_XCODE_CODE_SIGN_ENTITLEMENTS': 'Runner/AdHoc.entitlements',
        'FLUTTER_XCODE_CODE_SIGNING_ALLOWED': 'NO',
        'FLUTTER_XCODE_CODE_SIGNING_REQUIRED': 'NO',
        'FLUTTER_XCODE_PROVISIONING_PROFILE_SPECIFIER': '',
      });
    } else {
      xcodeEnv.addAll({
        // FLUTTER_XCODE_* settings are global xcodebuild arguments and also
        // reach every CocoaPods target. In particular, CODE_SIGN_ENTITLEMENTS
        // would make Pods resolve Runner/DirectDistribution.entitlements from
        // macos/Pods and fail. Build unsigned here; after install_name_tool has
        // finished, fix-macos-app-bundle.sh signs nested code inside-out and
        // signs the main app last with the direct-distribution entitlements.
        'FLUTTER_XCODE_CODE_SIGNING_ALLOWED': 'NO',
        'FLUTTER_XCODE_CODE_SIGNING_REQUIRED': 'NO',
        'FLUTTER_XCODE_ENABLE_HARDENED_RUNTIME': 'YES',
        'FLUTTER_XCODE_PROVISIONING_PROFILE_SPECIFIER': '',
      });
    }

    final version = await Build.readAppVersion();
    final stamp = buildNumber;
    final sha = await Build.shortGitSha();
    final defines = Build.dartDefines(gitCommit: sha, stamp: stamp);

    await Build.flutterPubGet();
    await Build.exec(
      [
        'flutter',
        'build',
        'macos',
        '--no-pub',
        '--release',
        if (storeProfile == null && outMode != 'app')
          '--dart-define=NAVO_DIRECT_INVOICES=true',
        if (storeProfile == null) '--dart-define=NAVO_SPARKLE=true',
        '--build-name=$version',
        '--build-number=$stamp',
        ...defines,
      ],
      name: 'flutter build macos',
      environment: xcodeEnv,
    );

    final appPath = p.join(
      Build.repoRoot,
      'build',
      'macos',
      'Build',
      'Products',
      'Release',
      'Navo.app',
    );
    if (!Directory(appPath).existsSync()) {
      throw StateError('Expected $appPath after flutter build macos');
    }
    await Build.validateMacosAppArm64(appPath);
    await Build.execScript(
      'scripts/release/embed-sparkle.sh',
      args: [appPath, storeProfile == null ? 'direct' : 'store'],
      name: 'prepare distribution-specific update components',
    );

    if (storeProfile != null) {
      await Build.ensureDistDir();
      await Build.execScript(
        'scripts/release/package-macos-store.sh',
        args: [
          appPath,
          storeProfile,
          p.join(Build.distDir, 'navo-$version+$stamp-macos-store.pkg'),
          team,
          bundleId ?? (throw StateError('Missing macOS bundle identifier.')),
        ],
        name: 'sign and package Mac App Store installer',
      );
      return;
    }

    signing ??= await Build.resolveMacosSigning(adHoc: adHoc);
    if (!adHoc) print('macOS DMG signing: ${signing.identity} (team $team)');

    // mdk ships versioned @rpath names + Homebrew LC_RPATH; without this other
    // Macs crash (missing abseil historically) or silently load brew libs.
    // install_name_tool invalidates signatures — always re-sign afterwards.
    final signIdentity = adHoc ? '-' : signing.identity;
    final embeddedProfile = File(
      p.join(appPath, 'Contents', 'embedded.provisionprofile'),
    );
    var entitlements = p.join(
      Build.repoRoot,
      'macos',
      'Runner',
      'DirectDistribution.entitlements',
    );
    final scratch = pushProfile == null
        ? null
        : await Directory.systemTemp.createTemp('navo-apns-signing-');
    try {
      if (pushProfile != null) {
        await pushProfile.copy(embeddedProfile.path);
        final signingEntitlements = p.join(scratch!.path, 'signing.plist');
        await File(entitlements).copy(signingEntitlements);
        entitlements = signingEntitlements;
        for (final entry in {
          'com.apple.developer.aps-environment': 'production',
          'com.apple.application-identifier': '$team.$bundleId',
          'com.apple.developer.team-identifier': team,
        }.entries) {
          await Build.exec([
            'plutil',
            '-insert',
            entry.key.replaceAll('.', r'\.'),
            '-string',
            entry.value,
            entitlements,
          ], name: 'prepare APNs signing entitlement');
        }
      } else if (embeddedProfile.existsSync()) {
        await embeddedProfile.delete();
      }
      await Build.execScript(
        'scripts/fix-macos-app-bundle.sh',
        args: [
          appPath,
          '--sign',
          signIdentity,
          if (!adHoc) ...['--entitlements', entitlements, '--hardened-runtime'],
        ],
        name: 'fix macOS app bundle (mdk rpaths + resign)',
      );
    } finally {
      await scratch?.delete(recursive: true);
    }
    if (!adHoc && signing.developerId) {
      await Build.verifyDirectDistributionApp(
        appPath,
        apnsEnabled: pushProfile != null,
      );
      print(
        pushProfile == null
            ? 'macOS DMG notifications: local (no APNs profile supplied).'
            : 'macOS DMG notifications: local and production APNs.',
      );
    }

    final suffix = adHoc ? 'macos-arm64-adhoc' : 'macos-arm64';
    final dmgPath = p.join(Build.distDir, 'navo-$version+$stamp-$suffix.dmg');
    await Build.createDmg(
      appPath: appPath,
      dmgPath: dmgPath,
      volumeName: 'Navo $version',
    );
    if (!adHoc && signing.developerId) {
      await Build.signDmg(dmgPath, signing.identity);
    }
    if (notarize) {
      await Build.notarizeDmg(dmgPath: dmgPath, profile: notaryProfile);
    }
    await Build.writeSha256(dmgPath);
    if (alsoZip) {
      final zipPath = p.join(Build.distDir, 'navo-$version+$stamp-$suffix.zip');
      await Build.zipDirectory(
        sourceDir: appPath,
        zipPath: zipPath,
        keepParent: true,
      );
    }
    if (!adHoc && !signing.developerId) {
      print(
        'NOTE: Notarize with Developer ID before sharing the DMG publicly '
        '(xcrun notarytool). Ad-hoc / Apple Development builds are local-only.',
      );
    } else if (!adHoc && signing.developerId && !notarize) {
      print(
        'NOTE: This DMG is Developer ID signed but not notarized. '
        'For public distribution, rebuild with --notarize '
        '--notary-profile=$notaryProfile.',
      );
    }
    print('Done. Artifacts under ${Build.distDir}');
  }
}
