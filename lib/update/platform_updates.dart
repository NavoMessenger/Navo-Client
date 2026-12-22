import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_review_prompt.dart';
import '../app/app_shutdown.dart';
import '../app/app_version.dart';
import '../legal/legal_urls.dart';
import '../platform/open_local_file.dart';
import 'distribution.dart';
import 'release.dart';

const bridge = MethodChannel('navo/update');

const _installer = MethodChannel('navo/install_source');
const _apple = MethodChannel('navo/store_environment');

Future<String?> _windowsResult(String method) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    final result = await bridge.invokeMethod<String>(method);
    if (result != 'pending') return result;
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  throw const HttpException('Store timed out');
}

Future<Distribution> distribution() async {
  if (Platform.isIOS || Platform.isMacOS) {
    final evidence = await _apple.invokeMapMethod<String, dynamic>(
      'updateEvidence',
    );
    return Distribution.apple(
      evidence ?? const {},
      macOS: Platform.isMacOS,
      sparkle: const bool.fromEnvironment('NAVO_SPARKLE'),
    );
  }
  if (Platform.isAndroid) {
    final build = await bridge.invokeMethod<String>('channel');
    final installer = await _installer.invokeMethod<String>('source');
    return Distribution.android(build, installer ?? 'unknown');
  }
  if (Platform.isWindows) {
    return Distribution.windowsPackage(await _windowsResult('channel'));
  }
  return Distribution.unknown;
}

Uri storeLink(String channel) => switch (channel) {
  'play' || 'playCopy' || 'playListing' => Uri.parse(LegalUrls.playStore),
  'testflight' => Uri.parse('https://testflight.apple.com/join/mC3AXH8K'),
  'ios' || 'macstore' => Uri.https(
    'apps.apple.com',
    '/app/id${AppReviewPrompt.appStoreId}',
    channel == 'macstore' ? {'platform': 'mac'} : null,
  ),
  'microsoft' ||
  'msixUnverified' => Uri.parse('ms-windows-store://downloadsandupdates'),
  _ when suffixes.containsKey(channel) => Uri.parse(releases),
  _ => throw StateError('No external update link for this distribution'),
};

Future<void> openManagedSource(Distribution source) async {
  if (source == Distribution.otherStore) {
    if (await _installer.invokeMethod<bool>('openStore') != true) {
      throw const HttpException('Store does not support an app details link');
    }
    return;
  }
  await external(storeLink(source.id));
}

Future<Release?> checkStore(String channel, AppVersion installed) async {
  final link = storeLink(channel);
  if (channel == 'play') {
    final result = await bridge
        .invokeMapMethod<String, dynamic>('check')
        .timeout(const Duration(seconds: 15));
    if (result == null) return null;
    return Release(
      channel,
      result['version'] as String,
      store: link,
      priority: result['important'] == true
          ? Priority.important
          : Priority.normal,
      ready: result['ready'] == true,
      resume: result['resume'] == true,
    );
  }
  if (channel == 'microsoft') {
    final result = await _windowsResult('check');
    return result == null ? null : Release(channel, result, store: link);
  }
  if (channel != 'ios' && channel != 'macstore') {
    throw StateError('Not a supported store');
  }
  final bundle = (await PackageInfo.fromPlatform()).packageName;
  final country =
      PlatformDispatcher.instance.locale.countryCode?.toLowerCase() ?? 'us';
  final uri = Uri.https('itunes.apple.com', '/lookup', {
    'bundleId': bundle,
    'country': country,
    'entity': channel == 'ios' ? 'software' : 'macSoftware',
  });
  final data = jsonDecode(utf8.decode(await readSmall(uri, limit: 512 * 1024)));
  return appleRelease(
    channel,
    installed.version,
    bundle,
    data['results'] as List,
  );
}

Release? appleRelease(
  String channel,
  String installed,
  String bundle,
  List results,
) {
  final mac = channel == 'macstore';
  final entries = results.whereType<Map>().where(
    (e) => e['bundleId'] == bundle && e['trackId'] is int,
  );
  final native = entries
      .where((e) => e['kind'] == (mac ? 'mac-software' : 'software'))
      .firstOrNull;
  // Apple's universal listing can return kind=software for both platforms.
  // Don't offer an iPhone-only binary to a Mac.
  final entry =
      native ??
      (mac
          ? entries
                .where(
                  (e) =>
                      e['kind'] == 'software' &&
                      e['supportedDevices'] is List &&
                      (e['supportedDevices'] as List).contains(
                        'MacDesktop-MacDesktop',
                      ),
                )
                .firstOrNull
          : null);
  if (entry == null) throw const FormatException('Store product unavailable');
  final version = entry['version'] as String;
  if (!newer(version, installed)) return null;
  return Release(
    channel,
    version,
    notes: {'en': entry['releaseNotes'] as String? ?? ''},
    store: Uri.https(
      'apps.apple.com',
      "/app/id${entry['trackId']}",
      mac ? {'platform': 'mac'} : null,
    ),
  );
}

Future<void> external(Uri uri) async {
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    throw const HttpException('Unavailable');
  }
}

Future<void> openUpdate(
  Release release,
  File? file,
  void Function() onError,
) async {
  switch (release.channel) {
    case 'play':
      try {
        if (await bridge.invokeMethod<bool>('install') == true) return;
      } on PlatformException {
        // Store page remains available if an in-app flow isn't permitted.
      }
      return external(release.store!);
    case 'arm64-v8a':
    case 'armeabi-v7a':
      final valid = await bridge.invokeMethod<bool>('verify', {
        'path': file!.path,
        'version': release.version,
      });
      if (valid != true) throw const FormatException('APK identity mismatch');
      final outcome = await AndroidApkInstaller.open(
        file.path,
        onError: (_) => onError(),
      );
      if (!outcome.isSuccess) onError();
    case 'windows':
      await Process.start(file!.path, const [
        '/NAVOUPDATE=1',
      ], mode: ProcessStartMode.detached);
      await AppShutdown.shared.prepare();
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    case 'macos':
      final frameworks = File(Platform.resolvedExecutable).parent.parent;
      final library = DynamicLibrary.open(
        '${frameworks.path}/Frameworks/libNavoSparkle.dylib',
      );
      library.lookupFunction<Void Function(), void Function()>(
        'navoCheckForUpdates',
      )();
    default:
      await external(release.store!);
  }
}
