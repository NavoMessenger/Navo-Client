import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/outgoing_media_files.dart';
import 'package:navo/platform/navo_clipboard.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const clipboard = MethodChannel('navo/clipboard');
  const temporary = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navo-keyboard-test-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      temporary,
      (_) async => directory.path,
    );
  });
  tearDown(() async {
    // Wait for the queued ownership journal before deleting its temporary root.
    await OutgoingMediaFiles.initialize();
    await OutgoingMediaFiles.flush(requireDurable: true);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(clipboard, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(temporary, null);
    debugDefaultTargetPlatformOverride = null;
    await directory.delete(recursive: true);
  });

  test(
    'keyboard bytes override incorrect or wildcard MIME and extension',
    () async {
      final bytes = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 1]);
      final entry = await readKeyboardInsertedImage(
        KeyboardInsertedContent(
          mimeType: 'image/*',
          uri: 'content://keyboard/photo',
          data: bytes,
        ),
      );
      expect(entry!.mimeType, 'image/jpeg');
      expect(entry.path, endsWith('.jpg'));
      expect(await File(entry.path).readAsBytes(), bytes);
    },
  );

  test(
    'URI-only keyboard images read the exact URI and sniff generic paths',
    () async {
      final bytes = Uint8List.fromList([
        0x89,
        0x50,
        0x4e,
        0x47,
        0x0d,
        0x0a,
        0x1a,
        0x0a,
      ]);
      final file = File('${directory.path}/keyboard.bin');
      await file.writeAsBytes(bytes);
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(clipboard, (
        call,
      ) async {
        calls.add(call);
        return {'path': file.path, 'mimeType': 'application/octet-stream'};
      });
      final entry = await readKeyboardInsertedImage(
        const KeyboardInsertedContent(
          mimeType: 'image/png',
          uri: 'content://keyboard/exact-image',
        ),
      );
      expect(calls.single.method, 'readInsertedContent');
      expect(calls.single.arguments['uri'], 'content://keyboard/exact-image');
      expect(entry!.mimeType, 'image/png');
      expect(entry.path, endsWith('.png'));
      expect(await File(entry.path).readAsBytes(), bytes);
    },
  );

  test(
    'unreadable URI never substitutes an unrelated clipboard image',
    () async {
      final calls = <String>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(clipboard, (
        call,
      ) async {
        calls.add(call.method);
        throw PlatformException(code: 'keyboard_image_unavailable');
      });
      await expectLater(
        readKeyboardInsertedImage(
          const KeyboardInsertedContent(
            mimeType: 'image/png',
            uri: 'content://keyboard/inaccessible',
          ),
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, ['readInsertedContent']);
    },
  );

  test(
    'non-image and remote URI payloads do not request clipboard access',
    () async {
      var calls = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(clipboard, (
        _,
      ) async {
        calls++;
        return null;
      });
      expect(
        await readKeyboardInsertedImage(
          const KeyboardInsertedContent(
            mimeType: 'text/plain',
            uri: 'content://keyboard/text',
          ),
        ),
        isNull,
      );
      expect(
        await readKeyboardInsertedImage(
          const KeyboardInsertedContent(
            mimeType: 'image/png',
            uri: 'https://example.com/image.png',
          ),
        ),
        isNull,
      );
      expect(calls, 0);
    },
  );

  test(
    'native text paste routes only to the current composer text handler',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        clipboard,
        (_) async => true,
      );
      final owner = Object();
      var imageCalls = 0;
      var textCalls = 0;
      Future<dynamic> pasteText() {
        final done = Completer<dynamic>();
        binding.defaultBinaryMessenger.handlePlatformMessage(
          'navo/clipboard',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('keyboardTextPaste'),
          ),
          (reply) =>
              done.complete(const StandardMethodCodec().decodeEnvelope(reply!)),
        );
        return done.future;
      }

      MobileComposerPasteBridge.activate(
        owner,
        () async {
          imageCalls++;
          return true;
        },
        textHandler: () async {
          textCalls++;
          return true;
        },
      );
      expect(await pasteText(), true);
      expect(textCalls, 1);
      expect(imageCalls, 0);
      MobileComposerPasteBridge.deactivate(owner);
      expect(await pasteText(), false);
    },
  );

  test(
    'iOS native paste belongs to the focused composer and coalesces duplicate events',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final enabled = <bool>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(clipboard, (
        call,
      ) async {
        if (call.method == 'setKeyboardPasteEnabled')
          enabled.add(call.arguments['enabled'] as bool);
        return true;
      });
      Future<dynamic> paste() {
        final done = Completer<dynamic>();
        binding.defaultBinaryMessenger.handlePlatformMessage(
          'navo/clipboard',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('keyboardPaste'),
          ),
          (reply) =>
              done.complete(const StandardMethodCodec().decodeEnvelope(reply!)),
        );
        return done.future;
      }

      final oldOwner = Object();
      final currentOwner = Object();
      var oldCalls = 0;
      var currentCalls = 0;
      final pending = Completer<bool>();
      MobileComposerPasteBridge.activate(oldOwner, () async {
        oldCalls++;
        return true;
      });
      MobileComposerPasteBridge.activate(currentOwner, () {
        currentCalls++;
        return pending.future;
      });
      MobileComposerPasteBridge.deactivate(oldOwner);
      final first = paste();
      await Future<void>.delayed(Duration.zero);
      expect(await paste(), false);
      expect(oldCalls, 0);
      expect(currentCalls, 1);
      final captionOwner = Object();
      var captionCalls = 0;
      MobileComposerPasteBridge.activate(captionOwner, () async {
        captionCalls++;
        return true;
      });
      expect(await paste(), true);
      expect(captionCalls, 1);
      MobileComposerPasteBridge.deactivate(currentOwner);
      pending.complete(true);
      expect(await first, true);
      MobileComposerPasteBridge.deactivate(captionOwner);
      expect(await paste(), false);
      await Future<void>.delayed(Duration.zero);
      expect(enabled, [true, false]);
    },
  );
}
