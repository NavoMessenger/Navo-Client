import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/os_deep_link_controller.dart';
import 'package:navo/app/pending_link_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DelayedStore extends PendingLinkStore {
  _DelayedStore(super.prefs);
  final restoreResult = Completer<List<PendingLink>>();
  @override
  Future<List<PendingLink>> load() => restoreResult.future;
}

class _UnavailableStore extends PendingLinkStore {
  _UnavailableStore(super.prefs);
  bool locked = true;
  @override
  Future<List<PendingLink>> load() async {
    if (locked) throw StateError('locked');
    return super.load();
  }

  @override
  Future<void> save(List<PendingLink> links) async {
    if (locked) throw StateError('locked');
    await super.save(links);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late PendingLinkStore store;
  late DateTime now;
  const invite = 'https://t.me/+PrivateInvite123';
  const chat = 'tg://resolve?domain=example';
  const claim = 'navo://passport?token=private-claim';
  OsDeepLinkController controller([PendingLinkStore? backend]) {
    final links = OsDeepLinkController(
      store: backend ?? store,
      clock: () => now,
    );
    addTearDown(links.dispose);
    return links;
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = PendingLinkStore(prefs);
    now = DateTime.utc(2026, 12, 25);
  });

  test(
    'restart retains order and isolates slots, logout and consumption',
    () async {
      final first = controller();
      first.handleUrl(invite);
      first.handleUrl(chat);
      first.activate(7);
      first.handleUrl(claim);
      await first.flushed;
      expect(prefs.getKeys(), {'navo.linkInstallation.v1'});
      final second = controller();
      await second.restore();
      expect(second.pendingUrls, [invite, chat]);
      expect(second.consumeNext(), invite);
      second.activate(7);
      expect(second.pendingUrls, [claim]);
      second.clearSlot(7);
      await second.flushed;
      final third = controller();
      await third.restore();
      expect(third.pendingUrls, [chat]);
      expect(third.consumeNext(), chat);
      await third.flushed;
      expect(await store.load(), isEmpty);
    },
  );

  test(
    'cold intent merges with saved URLs and preserves original TTL',
    () async {
      final delayed = _DelayedStore(prefs);
      final links = controller(delayed);
      final loading = links.restore();
      links.handleUrl(chat);
      expect(links.consumeNext(), isNull);
      delayed.restoreResult.complete([
        (
          slot: 0,
          received: now
              .subtract(const Duration(minutes: 14))
              .millisecondsSinceEpoch,
          url: invite,
        ),
        (slot: 0, received: now.millisecondsSinceEpoch, url: chat),
        (
          slot: 0,
          received: now.millisecondsSinceEpoch,
          url: 'https://example.org',
        ),
      ]);
      await loading;
      await links.flushed;
      expect(links.pendingUrls, [invite, chat]);
      now = now.add(const Duration(minutes: 2));
      final next = controller();
      await next.restore();
      expect(next.pendingUrls, [chat]);
      await next.flushed;
      now = now.add(const Duration(minutes: 14));
      final expired = controller();
      await expired.restore();
      await expired.flushed;
      expect(await store.load(), isEmpty);
    },
  );

  test('theme preview survives restart and malformed URLs stay out', () async {
    final payload = base64UrlEncode(
      utf8.encode('{"v":2,"appearanceMode":"light"}'),
    );
    final theme = 'navo://theme?d=$payload';
    final links = controller();
    links.handleUrl(theme);
    links.handleUrl('navo://theme?d=invalid');
    await links.flushed;
    final next = controller();
    await next.restore();
    await next.flushed;
    expect(next.pendingUrls, [theme]);
  });

  test('a new installation cannot replay retained Keychain items', () async {
    final links = controller();
    links.handleUrl(claim);
    await links.flushed;
    await prefs.clear();
    final next = controller();
    await next.restore();
    expect(next.pendingUrls, isEmpty);
    expect(await store.load(), isEmpty);
  });

  test('locked vault is retried and merged with live arrivals', () async {
    final prior = controller()..handleUrl(invite);
    await prior.flushed;
    final backend = _UnavailableStore(prefs);
    final links = controller(backend);
    await links.restore();
    links.handleUrl(chat);
    expect(links.pendingUrls, [chat]);
    backend.locked = false;
    await links.restore();
    await links.flushed;
    expect(links.pendingUrls, [invite, chat]);
  });

  test('failed dequeue write invalidates the stale snapshot', () async {
    final backend = _UnavailableStore(prefs)..locked = false;
    final links = controller(backend)..handleUrl(claim);
    await links.flushed;
    backend.locked = true;
    expect(links.consumeNext(), claim);
    await links.flushed;
    backend.locked = false;
    final next = controller();
    await next.restore();
    expect(next.pendingUrls, isEmpty);
  });

  test('logout while loading prevents stale restoration', () async {
    final delayed = _DelayedStore(prefs);
    final links = controller(delayed);
    final loading = links.restore();
    links.clearSlot(0);
    delayed.restoreResult.complete([
      (slot: 0, received: now.millisecondsSinceEpoch, url: invite),
    ]);
    await loading;
    await links.flushed;
    expect(links.pendingUrls, isEmpty);
  });
}
