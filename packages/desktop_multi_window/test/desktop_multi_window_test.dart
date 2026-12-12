import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('getBackendInfo decodes native readiness capabilities', () async {
    const channel = MethodChannel('mixin.one/desktop_multi_window');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getBackendInfo');
      return <String, Object>{
        'protocolVersion': desktopMultiWindowBackendProtocolVersion,
        'platform': 'macos',
        'mainWindowAttached': true,
        'supportsCreateWindow': true,
        'supportsChildEngines': true,
      };
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final info = await WindowController.getBackendInfo();

    expect(info.platform, 'macos');
    expect(info.isReady, isTrue);
  });

  test('backend capability mismatch is not ready', () {
    final info = DesktopMultiWindowBackendInfo.fromMap(<String, Object>{
      'protocolVersion': desktopMultiWindowBackendProtocolVersion + 1,
      'platform': 'macos',
      'mainWindowAttached': true,
      'supportsCreateWindow': true,
      'supportsChildEngines': true,
    });

    expect(info.isReady, isFalse);
  });

  test('WindowController.close targets the native window by id', () async {
    const channel = MethodChannel('mixin.one/desktop_multi_window');
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      received = call;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await WindowController.fromWindowId('child-42').close();

    expect(received?.method, 'window_close');
    expect(received?.arguments, <String, Object>{'windowId': 'child-42'});
  });
}
