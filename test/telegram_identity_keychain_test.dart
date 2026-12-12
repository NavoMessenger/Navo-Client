import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/resource/owner_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Developer ID builds can save, reload and remove a session', () async {
    String? saved;
    var protectedWriteAttempts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final options = call.arguments['options'] as Map;
      if (options['useDataProtectionKeyChain'] == 'true') {
        if (call.method == 'write') {
          protectedWriteAttempts++;
          throw PlatformException(
            code: 'Unexpected security result code',
            details: -34018,
          );
        }
        return null;
      }
      switch (call.method) {
        case 'write':
          saved = call.arguments['value'] as String;
          return null;
        case 'read':
          return saved;
        case 'delete':
          saved = null;
          return null;
        default:
          throw UnsupportedError(call.method);
      }
    });
    final expires = DateTime.now().add(const Duration(hours: 1));
    await TelegramIdentitySessionStore.save(
      123,
      'test-access',
      'test-refresh',
      expires.millisecondsSinceEpoch ~/ 1000,
    );
    expect(protectedWriteAttempts, 1);
    expect(await TelegramIdentitySessionStore.token(123), 'test-access');
    await TelegramIdentitySessionStore.remove(123);
    expect(await TelegramIdentitySessionStore.token(123), isNull);
  }, onPlatform: {'!mac-os': const Skip('macOS Keychain options')});
}
