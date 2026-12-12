import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/resource/resource_api.dart';
import 'package:navo/resource/resource_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ResourceController controller;
  late int activeSlot;
  late String? baseUrl, anonKey;
  late StreamController<int> accountChanges;

  setUp(() async {
    baseUrl = ResourceApi.baseUrl;
    anonKey = ResourceApi.anonKey;
    ResourceApi.configure();
    activeSlot = 0;
    accountChanges = StreamController<int>.broadcast(sync: true);
    SharedPreferences.setMockInitialValues({
      'navo.resource.0.session.v1': '{"tgUserId":42,"username":"accountA"}',
      'navo.resource.0.bindingCode.v1': 'challengeA',
      'navo.resource.0.bindingUrl.v1': 'https://t.me/test_bot?start=challengeA',
      'navo.resource.1.bindingCode.v1': 'challengeB',
      'navo.resource.1.bindingUrl.v1': 'https://t.me/test_bot?start=challengeB',
      'navo.resource.1.submissions.v1': '[{"chatId":100,"title":"B resource"}]',
    });
    controller = ResourceController.forTesting(
      prefs: await SharedPreferences.getInstance(),
      activeSlot: () => activeSlot,
      currentUserId: () async => activeSlot == 0 ? 42 : 43,
    );
    controller.initialize(
      await SharedPreferences.getInstance(),
      accountChanges: accountChanges.stream,
    );
    await controller.ensureLoaded();
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() async {
    await Future<void>.delayed(Duration.zero);
    controller.dispose();
    await accountChanges.close();
    ResourceApi.configure(baseUrl: baseUrl, anonKey: anonKey);
    ResourceApi.currentTgUserId = null;
  });

  test('binding data follows account without opening resource plaza', () async {
    expect(controller.boundTgUserId, 42);
    ResourceApi.currentTgUserId = 42;
    activeSlot = 1;
    await controller.ensureLoaded();
    expect(controller.boundTgUserId, isNull);
    expect(controller.pendingBindingCode, 'challengeB');
    expect(ResourceApi.currentTgUserId, isNull);
    activeSlot = 0;
    await controller.ensureLoaded();
    expect(controller.boundTgUserId, 42);
    expect(controller.pendingBindingCode, 'challengeA');
  });

  test(
    'manual binding reloads B before checking backend configuration',
    () async {
      activeSlot = 1;
      expect(await controller.startOwnerBinding(), isFalse); // Offline fixture.
      expect(controller.boundTgUserId, isNull);
      expect(controller.pendingBindingCode, 'challengeB');
    },
  );

  test(
    'automatic binding reloads B before its account ownership guard',
    () async {
      activeSlot = 1;
      expect(
        await controller.bindOwnerAutomatically(expectedTgUserId: 43),
        isFalse,
      );
      expect(controller.boundTgUserId, isNull);
      expect(controller.pendingBindingCode, 'challengeB');
    },
  );

  test('late page reload from A cannot restore A while B is active', () async {
    activeSlot = 1;
    await Future.wait([
      controller.ensureLoaded(),
      controller.ensureLoaded(),
      controller.reloadForAccount(0),
    ]);
    expect(controller.boundTgUserId, isNull);
    expect(controller.pendingBindingCode, 'challengeB');
  });

  test(
    'switch immediately activates identity but keeps resources lazy',
    () async {
      activeSlot = 1;
      accountChanges.add(11);
      // No await, page entry or ensureLoaded is needed for the identity switch.
      expect(controller.boundTgUserId, isNull);
      expect(controller.pendingBindingCode, 'challengeB');
      expect(ResourceApi.currentTgUserId, isNull);
      expect(controller.catalogLoading, isFalse);
      expect(controller.submissions, isEmpty);
      await controller.ensureIdentityLoaded();
      expect(controller.submissions, isEmpty);
      await controller.ensureLoaded();
      expect(controller.submissions.single.chatId, 100);
    },
  );

  test('cached new identity becomes active and A remains saved', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('navo.resource.1.session.v1', '{"tgUserId":43}');
    activeSlot = 1;
    accountChanges.add(11);
    expect(controller.boundTgUserId, 43);
    expect(ResourceApi.currentTgUserId, 43);
    expect(controller.submissions, isEmpty);
    activeSlot = 0;
    accountChanges.add(10);
    expect(controller.boundTgUserId, 42);
    expect(ResourceApi.currentTgUserId, 42);
  });

  test(
    'promotion status loads without loading catalog or duplicating cache',
    () async {
      activeSlot = 1;
      accountChanges.add(11);
      await controller.syncRemoteSubmissions();
      expect(controller.submissions.single.chatId, 100);
      expect(controller.catalogLoading, isFalse);
      expect(controller.catalog, isEmpty);
      await controller.ensureLoaded();
      expect(controller.submissions.length, 1);
    },
  );

  test(
    'delayed A identity check cannot mutate B or start its content load',
    () async {
      final gate = Completer<int?>();
      final prefs = await SharedPreferences.getInstance();
      controller.dispose();
      controller = ResourceController.forTesting(
        prefs: prefs,
        activeSlot: () => activeSlot,
        currentUserId: () => gate.future,
      );
      controller.initialize(prefs, accountChanges: accountChanges.stream);
      await controller.ensureLoaded();
      activeSlot = 1;
      accountChanges.add(11);
      gate.complete(
        999,
      ); // Would clear or relocate A's data if it were accepted.
      await Future<void>.delayed(Duration.zero);
      expect(controller.pendingBindingCode, 'challengeB');
      expect(controller.submissions, isEmpty);
      expect(prefs.getString('navo.resource.0.session.v1'), contains('42'));
    },
  );
}
