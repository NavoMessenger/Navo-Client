import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/open_local_file.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/open_local_file');
  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  Future<void> event(String method, String id, String status) async {
    final done = Completer<void>();
    unawaited(
      binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, {'requestId': id, 'status': status}),
        ),
        (_) => done.complete(),
      ),
    );
    await done.future;
  }

  test(
    'APK identification accepts original names and exact MIME, excludes bundles and ZIP',
    () {
      expect(
        isAndroidApkFile(fileName: 'Application.APK', path: '/cache/hash'),
        isTrue,
      );
      expect(isAndroidApkFile(path: '/cache/application.apk'), isTrue);
      expect(
        isAndroidApkFile(path: '/cache/hash', mimeType: androidApkMimeType),
        isTrue,
      );
      expect(
        isAndroidApkFile(
          fileName: 'a.apk',
          mimeType: 'application/octet-stream',
        ),
        isTrue,
      );
      for (final name in [
        'a.zip',
        'a.pdf',
        'a.xapk',
        'a.apkm',
        'apk',
        'a.apk.zip',
      ]) {
        expect(
          isAndroidApkFile(fileName: name, mimeType: 'application/zip'),
          isFalse,
        );
      }
    },
  );

  test(
    'installer receives original hash path and returns immediately while Settings is open',
    () async {
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return {'status': 'opened', 'pendingInstall': true};
      });
      final result = await AndroidApkInstaller.open('/tdlib/documents/hash');
      expect(result.status, OpenLocalFileStatus.opened);
      expect(calls.single.method, 'installApk');
      expect(calls.single.arguments['path'], '/tdlib/documents/hash');
      expect(calls.single.arguments['requestId'], isNotEmpty);
      await event(
        'installFinished',
        calls.single.arguments['requestId'] as String,
        'cancelled',
      );
    },
  );

  test(
    'delayed failure is delivered once and stale requests do not report to the new caller',
    () async {
      final ids = <String>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        ids.add(call.arguments['requestId'] as String);
        return {'status': 'opened', 'pendingInstall': true};
      });
      final oldErrors = <OpenLocalFileResult>[];
      final errors = <OpenLocalFileResult>[];
      await AndroidApkInstaller.open('/old', onError: oldErrors.add);
      await AndroidApkInstaller.open('/new', onError: errors.add);
      await event('installError', ids.first, 'missing');
      expect(oldErrors, isEmpty);
      expect(errors, isEmpty);
      await event('installError', ids.last, 'noApp');
      await event('installError', ids.last, 'noApp');
      expect(errors.single.status, OpenLocalFileStatus.noApp);
    },
  );

  test(
    'cancelled authorization and successful launch clear callbacks without an error',
    () async {
      String? id;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        id = call.arguments['requestId'] as String;
        return {'status': 'opened', 'pendingInstall': true};
      });
      final errors = <OpenLocalFileResult>[];
      for (final status in ['cancelled', 'opened']) {
        await AndroidApkInstaller.open('/apk', onError: errors.add);
        await event('installFinished', id!, status);
        await event('installError', id!, 'failed');
      }
      expect(errors, isEmpty);
    },
  );

  test(
    'missing channel and native failures never fall back to a chooser or sharing',
    () async {
      expect(
        (await AndroidApkInstaller.open('/apk')).status,
        OpenLocalFileStatus.failed,
      );
      final methods = <String>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        methods.add(call.method);
        return {'status': 'permissionDenied'};
      });
      expect(
        (await AndroidApkInstaller.open('/apk')).status,
        OpenLocalFileStatus.permissionDenied,
      );
      expect(methods, ['installApk']);
    },
  );
}
