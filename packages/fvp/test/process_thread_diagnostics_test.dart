import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/fvp.dart' as fvp;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fvp');

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('reports the platform process thread count', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'DebugProcessThreadCount');
      return 37;
    });

    expect(await fvp.debugProcessThreadCount(), 37);
  });

  test('returns null when the host does not implement diagnostics', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw MissingPluginException();
    });

    expect(await fvp.debugProcessThreadCount(), isNull);
  });
}
