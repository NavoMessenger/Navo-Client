import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/miniapp/mini_app_upload.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const permissionChannel = MethodChannel(
    'flutter.baseflow.com/permissions/methods',
  );
  const single = FileSelectorParams(
    isCaptureEnabled: false,
    acceptTypes: ['image/*'],
    mode: FileSelectorMode.open,
  );
  late MiniAppUpload upload;
  late List<MethodCall> calls;
  late List<String> reply;

  setUp(() {
    upload = MiniAppUpload();
    calls = [];
    reply = ['content://media/a', 'content://media/b'];
    messenger.setMockMethodCallHandler(miniAppUploadChannel, (call) async {
      calls.add(call);
      return reply;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(miniAppUploadChannel, null);
    messenger.setMockMethodCallHandler(permissionChannel, null);
  });

  test(
    'image input only sends a single selected URI and no capture prompt',
    () async {
      expect(await upload.choose(single), ['content://media/a']);
      expect(calls.single.method, 'choose');
      expect(calls.single.arguments, {
        'types': ['image/*'],
        'multiple': false,
        'capture': null,
      });
    },
  );
  test(
    'multiple input preserves order, normalizes accept, rejects private paths and duplicates',
    () async {
      reply = [
        'file:///private',
        'https://example.org',
        'content://media/a',
        'content://media/a',
        'content://docs/2',
      ];
      const params = FileSelectorParams(
        isCaptureEnabled: false,
        acceptTypes: ['IMAGE/PNG, .PDF', 'video/*', 'image/png'],
        mode: FileSelectorMode.openMultiple,
      );
      expect(await upload.choose(params), [
        'content://media/a',
        'content://docs/2',
      ]);
      expect(calls.single.arguments, {
        'types': ['image/png', '.pdf', 'video/*'],
        'multiple': true,
        'capture': null,
      });
    },
  );
  test(
    'unrestricted inputs, cancellation, and picker errors allow retry',
    () async {
      const any = FileSelectorParams(
        isCaptureEnabled: false,
        acceptTypes: ['*/*', 'image/*'],
        mode: FileSelectorMode.open,
      );
      reply = [];
      expect(await upload.choose(any), isEmpty);
      expect(calls.single.arguments['types'], isEmpty);
      messenger.setMockMethodCallHandler(
        miniAppUploadChannel,
        (_) async => throw PlatformException(code: 'busy'),
      );
      expect(await upload.choose(single), isEmpty);
      messenger.setMockMethodCallHandler(
        miniAppUploadChannel,
        (_) async => ['content://docs/1'],
      );
      expect(await upload.choose(single), ['content://docs/1']);
    },
  );
  test(
    'explicit capture requests camera permission and falls back when denied',
    () async {
      var granted = false;
      messenger.setMockMethodCallHandler(permissionChannel, (call) async {
        expect(call.method, 'requestPermissions');
        return {Permission.camera.value: granted ? 1 : 0};
      });
      const camera = FileSelectorParams(
        isCaptureEnabled: true,
        acceptTypes: ['image/*'],
        mode: FileSelectorMode.open,
      );
      await upload.choose(camera);
      expect(calls.single.arguments['capture'], isNull);
      granted = true;
      await upload.choose(camera);
      expect(calls.last.arguments['capture'], 'image');
    },
  );
  for (final close in [false, true]) {
    test(
      'ignore overlapping picker and stale result after ${close ? "close" : "navigation"}',
      () async {
        final pending = Completer<List<String>>();
        messenger.setMockMethodCallHandler(
          miniAppUploadChannel,
          (_) => pending.future,
        );
        final first = upload.choose(single);
        expect(await upload.choose(single), isEmpty);
        if (close) {
          upload.close();
        } else {
          upload.invalidate();
        }
        pending.complete(reply);
        expect(await first, isEmpty);
        expect(
          await upload.choose(single),
          close ? <String>[] : ['content://media/a'],
        );
      },
    );
  }
}
