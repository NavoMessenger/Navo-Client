import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/tgcalls_media_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/call_media');
  test(
    'screen enumeration errors are not reported as an empty source list',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'listScreenSources') {
          throw PlatformException(
            code: 'call_media',
            message: 'capture service unavailable',
          );
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final engine = TgcallsMediaEngine();
      await expectLater(
        engine.listScreenSources(),
        throwsA(isA<PlatformException>()),
      );
      await engine.dispose();
    },
  );
}
