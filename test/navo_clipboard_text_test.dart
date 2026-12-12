import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/navo_clipboard.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/clipboard');
  var stockReads = 0;
  setUp(() {
    stockReads = 0;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') stockReads++;
        return {'text': 'stock'};
      },
    );
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
  test('iOS reads text through the asynchronous provider channel', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'readText');
      return '中文\nhttps://example.test';
    });
    expect((await NavoClipboard.readText())?.text, '中文\nhttps://example.test');
    expect(stockReads, 0);
  });
  test(
    'denied or empty paste never retries through the blocking reader',
    () async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      expect(await NavoClipboard.readText(), isNull);
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        _,
      ) async {
        throw PlatformException(code: 'denied');
      });
      expect(await NavoClipboard.readText(), isNull);
      expect(stockReads, 0);
    },
  );
  test('older hosts and other platforms retain text paste', () async {
    expect((await NavoClipboard.readText())?.text, 'stock');
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect((await NavoClipboard.readText())?.text, 'stock');
    expect(stockReads, 2);
  });
}
