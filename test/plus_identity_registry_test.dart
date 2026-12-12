import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_identity_service.dart';

Map<String, dynamic> session(String telegramId, String owner) => {
  'access_token': 'access-$telegramId',
  'refresh_token': 'refresh-$telegramId',
  'expires_at': 4102444800,
  'tg_user_id': telegramId,
  'navo_display_name': 'Account $telegramId',
  'user': {'id': owner},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'legacy single session migrates after the registry write succeeds',
    () async {
      const storage = FlutterSecureStorage();
      final legacy = session('101', 'owner-a');
      FlutterSecureStorage.setMockInitialValues({
        'navo.plus.session': jsonEncode(legacy),
      });
      final identity = PlusIdentityService();
      addTearDown(identity.dispose);

      await identity.initialize();

      expect(identity.verifiedTelegramIds, {'101'});
      expect(identity.telegramId, '101');
      expect(await storage.read(key: 'navo.plus.session'), isNull);
      expect(await storage.read(key: 'navo.plus.session.101'), isNotNull);
      expect(
        jsonDecode((await storage.read(key: 'navo.plus.session.ids'))!) as List,
        ['101'],
      );
    },
  );

  test(
    'sessions are kept per Telegram account and removed with device login',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final identity = PlusIdentityService();
      addTearDown(identity.dispose);

      await identity.initialize();
      await identity.accept(session('101', 'owner-a'));
      await identity.accept(session('202', 'owner-b'));
      expect(identity.verifiedTelegramIds, {'101', '202'});

      expect(identity.owner, 'owner-b');
      await identity.removeTelegramId('101');

      expect(identity.verifiedTelegramIds, {'202'});
      expect(identity.sessionFor('101'), isNull);
      expect(identity.owner, 'owner-b');

      await identity.retainLoggedInAccounts(<String>{});
      expect(identity.signedIn, isFalse);
    },
  );
}
