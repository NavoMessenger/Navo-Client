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
import 'release.dart';

const bridge = MethodChannel('navo/update');

Future<String> distribution() async {
  if (Platform.isIOS) return 'ios';
  if (Platform.isMacOS) {
    return const bool.fromEnvironment('NAVO_SPARKLE') ? 'macos' : 'macstore';
  }
  if (Platform.isAndroid || Platform.isWindows) {
    final value = await bridge.invokeMethod<String>('channel');
    if (value != null) return value;
  }
  throw UnsupportedError('No supported distribution');
}

Uri storeLink(String channel) => switch (channel) {
  'play' => Uri.parse(LegalUrls.playStore),
  'ios' || 'macstore' => Uri.parse(
    'https://apps.apple.com/app/id${AppReviewPrompt.appStoreId}',
  ),
  'microsoft' => Uri.parse('ms-windows-store://downloadsandupdates'),
  _ => Uri.parse(releases),
};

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
    for (int n = 0; n < 40; n++) {
      final result = await bridge.invokeMethod<String>('check');
      if (result != 'pending') {
        return result == null ? null : Release(channel, result, store: link);
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    throw const HttpException('Store timed out');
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
