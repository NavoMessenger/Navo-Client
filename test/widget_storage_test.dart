import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/widget_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'game saves cannot collide across accounts, chats or messages',
    () async {
      const keys = ['42/10/100', '43/10/100', '42/11/100', '42/10/101'];
      for (var i = 0; i < keys.length; i++) {
        await WidgetStorageControl.saveWindows(keys[i], 'local', {
          'score': '$i',
        });
      }
      for (var i = 0; i < keys.length; i++) {
        final saved = await WidgetStorageControl.loadWindows(keys[i]);
        expect(saved['local'], {'score': '$i'});
      }
      await WidgetStorageControl.saveWindows(keys.first, 'session', {
        'round': '7',
      });
      expect((await WidgetStorageControl.loadWindows(keys.first))['session'], {
        'round': '7',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('telegram_widget/${keys.first}'), '{"score":"0"}');
      expect(
        prefs.getKeys().length,
        keys.length,
      ); // Session data stays in memory.
    },
  );

  test(
    'permanent deletion uses account owner and ignores nonpermanent removal',
    () async {
      if (!(Platform.isMacOS ||
          Platform.isIOS ||
          Platform.isAndroid ||
          Platform.isWindows)) {
        return;
      }
      const channel = MethodChannel('navo/widgets');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      WidgetStorageControl.registerOwner(900, 42);
      await WidgetStorageControl.saveWindows('42/10/100', 'local', {
        'score': '9',
      });
      await WidgetStorageControl.saveWindows('43/10/100', 'local', {
        'score': '8',
      });
      final update = <String, dynamic>{
        '@type': 'updateDeleteMessages',
        'chat_id': 10,
        'message_ids': [100],
        'is_permanent': false,
      };
      WidgetStorageControl.consumeUpdate(900, update);
      await Future<void>.delayed(Duration.zero);
      expect(calls, isEmpty);
      WidgetStorageControl.consumeUpdate(900, {
        ...update,
        'is_permanent': true,
      });
      await Future<void>.delayed(Duration.zero);
      if (Platform.isWindows) {
        expect(
          (await WidgetStorageControl.loadWindows('42/10/100'))['local'],
          isEmpty,
        );
        expect((await WidgetStorageControl.loadWindows('43/10/100'))['local'], {
          'score': '8',
        });
      } else {
        expect(calls.single.method, 'deleteMessages');
        expect(calls.single.arguments, {
          'keys': ['42/10/100'],
        });
        await WidgetStorageControl.clearOwner(42);
        expect(calls.last.method, 'clearStorage');
        expect(calls.last.arguments, {'owner': 42});
      }
    },
  );
}
