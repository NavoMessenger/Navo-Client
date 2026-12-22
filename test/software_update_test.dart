import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_version.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/update/distribution.dart';
import 'package:navo/update/platform_updates.dart';
import 'package:navo/update/release.dart';
import 'package:navo/update/update_key.dart';
import 'package:navo/update/update_service.dart';
import 'package:navo/update/update_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Headers implements HttpHeaders {
  _Headers(this.range);
  final String? range;
  @override
  String? value(String name) => name == 'content-range' ? range : null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(List<int> bytes, {String? range})
    : statusCode = range == null ? 200 : 206,
      contentLength = bytes.length,
      headers = _Headers(range),
      super(Stream.value(bytes));
  @override
  final int statusCode;
  @override
  final int contentLength;
  @override
  final HttpHeaders headers;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const version = '4.10.1';
  const build = 26122215;
  const name = 'navo-4.10.1+26122215-windows-setup.exe';
  final bytes = utf8.encode('signed test release');
  final hash = sha256.convert(bytes).toString();
  final update = Release(
    'windows',
    version,
    build: build,
    size: bytes.length,
    name: name,
    hash: hash,
  );

  test(
    'universal App Store listing and native Mac listing are distinguished',
    () {
      const phone = {
        'kind': 'software',
        'bundleId': 'im.navo.app',
        'trackId': 123,
        'version': '4.3.3',
      };
      const universal = {
        ...phone,
        'supportedDevices': ['MacDesktop-MacDesktop'],
      };
      final mac = {...phone, 'kind': 'mac-software', 'version': '4.3.2'};
      Release? lookup(String channel, List entries) =>
          appleRelease(channel, '4.3.1', 'im.navo.app', entries);
      expect(
        lookup('macstore', [universal])?.store?.queryParameters['platform'],
        'mac',
      );
      expect(lookup('macstore', [universal, mac])?.version, '4.3.2');
      expect(lookup('ios', [phone, mac])?.version, '4.3.3');
      expect(() => lookup('macstore', [phone]), throwsFormatException);
      expect(() => lookup('ios', [mac]), throwsFormatException);
      expect(
        () => lookup('ios', [
          {...phone, 'bundleId': 'wrong'},
        ]),
        throwsFormatException,
      );
      expect(appleRelease('ios', '4.3.4', 'im.navo.app', [universal]), isNull);
    },
  );

  test(
    'Android installer evidence cannot enable APK updates for Play builds',
    () {
      expect(Distribution.android('arm64-v8a', 'file'), Distribution.arm64);
      expect(
        Distribution.android('armeabi-v7a', 'unknown'),
        Distribution.arm32,
      );
      expect(
        Distribution.android('arm64-v8a', 'other'),
        Distribution.otherStore,
      );
      expect(
        Distribution.android('arm64-v8a', 'play'),
        Distribution.playListing,
      );
      expect(Distribution.android('play', 'play'), Distribution.play);
      expect(Distribution.android('play', 'file'), Distribution.playCopy);
      expect(Distribution.android('play', 'other'), Distribution.otherStore);
      expect(Distribution.android(null, 'unknown'), Distribution.unknown);
      for (final source in ['play', 'file', 'other', 'unknown']) {
        expect(Distribution.android('play', source).direct, isFalse);
      }
    },
  );

  test(
    'Apple profile, receipt, and direct Mac evidence resolve independently',
    () {
      Distribution ios(Map<String, dynamic> evidence) =>
          Distribution.apple(evidence, macOS: false, sparkle: false);
      Distribution mac(Map<String, dynamic> evidence, {bool sparkle = true}) =>
          Distribution.apple(evidence, macOS: true, sparkle: sparkle);
      const live = {'receipt': 'production', 'exists': true};
      const beta = {'receipt': 'sandbox', 'exists': false};
      const direct = {
        'sparkle': true,
        'publicKey': updatePublicKey,
        'feed': '$releases/latest/download/appcast.xml',
      };
      expect(ios(live), Distribution.ios);
      expect(ios(beta), Distribution.testFlight);
      expect(ios({...beta, 'profile': true}), Distribution.signedIos);
      expect(ios({...beta, 'development': true}), Distribution.signedIos);
      expect(
        ios({'receipt': 'production', 'exists': false}),
        Distribution.unknown,
      );
      expect(mac({...live, ...direct}), Distribution.macStore);
      expect(mac(beta, sparkle: false), Distribution.testFlight);
      expect(mac({...direct, 'profile': true}), Distribution.mac);
      expect(mac(direct, sparkle: false), Distribution.unknown);
      expect(mac({...direct, 'publicKey': 'other'}), Distribution.unknown);
      expect(
        mac({...direct, 'feed': 'https://example.org/'}),
        Distribution.unknown,
      );
      expect(mac({}), Distribution.unknown);
      expect(storeLink('testflight').host, 'testflight.apple.com');
      expect(storeLink('macstore').queryParameters['platform'], 'mac');
    },
  );

  test('Windows packaged and unconfirmed channels never offer an EXE', () {
    expect(Distribution.windowsPackage('windows').direct, isTrue);
    expect(Distribution.windowsPackage('microsoft').canCheck, isTrue);
    for (final status in [
      'msix',
      'msixUnverified',
      null,
      'pending',
      'invalid',
    ]) {
      final result = Distribution.windowsPackage(status);
      expect(result.direct, isFalse);
      expect(result.canCheck, isFalse);
    }
    for (final id in ['msix', 'signedIos', 'otherStore', 'unknown']) {
      expect(() => storeLink(id), throwsStateError);
    }
  });

  test('version order, rebuild and downgrade protection', () {
    expect(newer(version, '4.9.9'), isTrue);
    expect(newer(version, version, build: build, current: build - 1), isTrue);
    expect(newer(version, version, build: build, current: build), isFalse);
    expect(newer('4.10.0', version, build: build + 1), isFalse);
    expect(newer('4.10.0', '4.10'), isFalse);
    expect(() => newer('v1..2', version), throwsFormatException);
  });

  test('only allow pinned release hosts over TLS', () {
    expect(trusted(update.url), isTrue);
    expect(
      update.url.toString(),
      '$releases/download/v4.10.1-build.26122215/navo-4.10.1%2B26122215-windows-setup.exe',
    );
    for (final url in [
      'http://github.com',
      'https://github.com.evil.example',
      'https://evil@github.com',
      'https://github.com:444',
    ]) {
      expect(trusted(Uri.parse(url)), isFalse);
    }
  });

  test(
    'verify exact manifest bytes, match ABI and reject substituted artifacts',
    () async {
      final ed = Ed25519();
      final pair = await ed.newKeyPair();
      final key = base64Encode((await pair.extractPublicKey()).bytes);
      final files = {
        for (final entry in suffixes.entries)
          entry.key: <String, Object>{
            'name': 'navo-$version+$build-${entry.value}',
            'size': bytes.length,
            'sha256': hash,
          },
      };
      List<int> payload() => utf8.encode(
        jsonEncode({
          'schema': 1,
          'build': build,
          'version': version,
          'files': files,
          'priority': 'important',
          'notes': {'zhHans': '新版本', 'en': 'New version'},
        }),
      );
      final data = payload();
      final sig = base64Encode((await ed.sign(data, keyPair: pair)).bytes);
      for (final target in suffixes.keys) {
        final parsed = await Release.verify(data, sig, target, key: key);
        expect(parsed.name, endsWith(suffixes[target]!));
        expect(parsed.description('zhHans'), '新版本');
        expect(parsed.description('ko'), 'New version');
        expect(parsed.priority, Priority.important);
      }
      await expectLater(
        Release.verify(data, sig, 'windows'),
        throwsFormatException,
      );
      await expectLater(
        Release.verify([...data, 32], sig, 'windows', key: key),
        throwsFormatException,
      );
      await expectLater(
        Release.verify(data, sig, 'play', key: key),
        throwsFormatException,
      );
      files['windows']!['name'] = '../other.exe';
      final changed = payload();
      final signed = base64Encode(
        (await ed.sign(changed, keyPair: pair)).bytes,
      );
      await expectLater(
        Release.verify(changed, signed, 'windows', key: key),
        throwsFormatException,
      );
    },
  );

  test('later and skip apply to one release and respect priority', () {
    bool prompt(Release r, {int now = 42, String? skip}) =>
        mayPrompt(r, skipped: skip, laterId: update.id, until: 43, now: now);
    expect(prompt(update), isFalse);
    expect(prompt(update, now: 43), isTrue);
    expect(prompt(update, now: 44, skip: update.id), isFalse);
    expect(
      prompt(
        const Release('windows', version, build: build + 1),
        skip: update.id,
      ),
      isTrue,
    );
    expect(
      prompt(
        const Release(
          'windows',
          version,
          build: build,
          priority: Priority.important,
        ),
        now: 44,
        skip: update.id,
      ),
      isTrue,
    );
    expect(
      prompt(
        const Release(
          'windows',
          version,
          build: build,
          priority: Priority.required,
        ),
        skip: update.id,
      ),
      isTrue,
    );
  });

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('update-test-');
  });
  tearDown(() async {
    await tmp.delete(recursive: true);
  });
  for (final resume in [true, false]) {
    test('partial download, server supports Range = $resume', () async {
      await File('${tmp.path}/$name.part').writeAsBytes(bytes.take(4).toList());
      final file = await Transfer().download(
        update,
        tmp,
        (_) {},
        request: (offset) async {
          expect(offset, 4);
          return resume
              ? _Response(
                  bytes.sublist(4),
                  range: 'bytes 4-${bytes.length - 1}/${bytes.length}',
                )
              : _Response(bytes);
        },
      );
      expect(await file.readAsBytes(), bytes);
      expect(await File('${file.path}.part').exists(), isFalse);
    });
  }
  test('corrupt, cancelled or invalid range never reaches installer', () async {
    await expectLater(
      Transfer().download(
        update,
        tmp,
        (_) {},
        request: (_) async => _Response(List.filled(bytes.length, 0)),
      ),
      throwsFormatException,
    );
    expect(await File('${tmp.path}/$name.part').exists(), isFalse);
    await expectLater(
      Transfer().download(
        update,
        tmp,
        (_) {},
        request: (_) async => _Response(bytes, range: 'bytes 1-9/10'),
      ),
      throwsA(isA<HttpException>()),
    );
    final task = Transfer();
    await expectLater(
      task.download(
        update,
        tmp,
        (_) {},
        request: (_) async {
          task.cancel();
          return _Response(bytes);
        },
      ),
      throwsA(isA<HttpException>()),
    );
    expect(await File('${tmp.path}/$name').exists(), isFalse);
  });

  testWidgets('settings show direct controls only on downloadable builds', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    final service = UpdateService.shared;
    for (final wide in [false, true]) {
      tester.view.physicalSize = wide
          ? const Size(980, 900)
          : const Size(340, 740);
      for (final source in Distribution.values) {
        final channel = source.id;
        service.source = source;
        service.state = source.canCheck
            ? UpdateState.available
            : UpdateState.managed;
        service.release = source.canCheck
            ? Release(channel, version, notes: const {'en': 'Release notes'})
            : null;
        service.installed = const AppVersion(
          version: '4.2.1',
          buildNumber: '421',
          commit: 'local',
        );
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: wide
                  ? ThemeData(
                      brightness: Brightness.dark,
                      extensions: [AppColors.dark],
                    )
                  : ThemeData(extensions: [AppColors.light]),
              home: UpdateView(key: ValueKey(channel)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(AppStrings.t(AppStringKeys.updateChannel)),
          findsOneWidget,
        );
        expect(
          find.text(AppStrings.t(AppStringKeys.updateMethod)),
          findsOneWidget,
        );
        expect(
          find.text('Release notes'),
          source.canCheck ? findsOneWidget : findsNothing,
        );
        if (!source.canCheck) {
          expect(
            find.text(AppStrings.t(AppStringKeys.updateLatest)),
            findsNothing,
          );
          expect(
            find.text(AppStrings.t(AppStringKeys.updateDownload)),
            findsNothing,
          );
          expect(
            find.text(AppStrings.t(AppStringKeys.updateReleases)),
            findsNothing,
          );
        }
        if (source == Distribution.testFlight) {
          expect(
            find.text(AppStrings.t(AppStringKeys.updateOpenBeta)),
            findsOneWidget,
          );
        }
        expect(
          find.text(AppStrings.t(AppStringKeys.updateWifi)),
          source.direct && source != Distribution.mac
              ? findsOneWidget
              : findsNothing,
        );
        if (source == Distribution.playCopy) {
          expect(
            find.text(AppStrings.t(AppStringKeys.updatePlayCopy)),
            findsOneWidget,
          );
          expect(find.text('Google Play'), findsOneWidget);
        }
        if (source == Distribution.mac) {
          expect(
            find.text(AppStrings.t(AppStringKeys.updateSparkle)),
            findsOneWidget,
          );
        }
        if (source == Distribution.msix || source == Distribution.signedIos) {
          expect(
            find.text(AppStrings.t(AppStringKeys.updateManual)),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      }
    }
  });
}
