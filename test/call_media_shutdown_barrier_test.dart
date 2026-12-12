import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/tgcalls_media_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('process shutdown waits for native ntgcalls stop reply', () async {
    const channel = MethodChannel('navo/call_media');
    final nativeStop = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          expect(call.method, 'stop');
          return nativeStop.future;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final engine = TgcallsMediaEngine();
    var completed = false;
    final shutdown = engine.prepareForShutdown().then((_) => completed = true);
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);

    nativeStop.complete();
    await shutdown;
    expect(completed, isTrue);
  });
}
