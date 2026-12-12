import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_scope_settings.dart';

void main() {
  const scopes = ['private', 'group', 'channel'];
  late Map<String, Map<String, dynamic>> server;
  late List<Map<String, dynamic>> writes;
  late bool current;
  late int failures;
  late NotificationScopeSettings settings;
  Future<void> Function(Map<String, dynamic>)? beforeWrite;

  setUp(() {
    current = true;
    failures = 0;
    writes = [];
    beforeWrite = null;
    server = {
      for (final scope in scopes)
        scope: {
          '@type': 'scopeNotificationSettings',
          'sound_id': 0,
          'mute_for': 42,
          'show_preview': false,
          'story_sound_id': 999,
          'use_default_mute_stories': true,
        },
    };
    settings = NotificationScopeSettings(
      isCurrent: () => current,
      onWriteFailure: () => failures++,
      query: (request) async {
        final scope = (request['scope'] as Map)['@type'] as String;
        if (request['@type'] == 'setScopeNotificationSettings') {
          await beforeWrite?.call(request);
          writes.add(request);
          server[scope] = Map.from(request['notification_settings'] as Map);
          return {'@type': 'ok'};
        }
        return Map.of(server[scope]!);
      },
    );
  });
  var disposed = false;
  setUp(() => disposed = false);
  tearDown(() {
    if (!disposed) settings.dispose();
  });

  test('sound values follow TDLib and enabling preserves custom sounds', () {
    expect(notificationSoundEnabled(0), isFalse);
    expect(notificationSoundEnabled(-1), isTrue);
    expect(notificationSoundEnabled(72), isTrue);
    expect(notificationSoundForToggle(0, true), -1);
    expect(notificationSoundForToggle(-1, true), -1);
    expect(notificationSoundForToggle(72, true), 72);
    expect(notificationSoundForToggle(72, false), 0);
  });

  test('all scopes persist sound without changing other settings', () async {
    await settings.load(scopes);
    await settings.setOverrides({
      for (final scope in scopes) scope: {'sound_id': -1},
    });
    expect(writes, hasLength(3));
    for (final scope in scopes) {
      expect(settings.settings(scope)!['sound_id'], -1);
      expect(server[scope]!['mute_for'], 42);
      expect(server[scope]!['show_preview'], false);
      expect(server[scope]!['story_sound_id'], 999);
    }
    final fresh = NotificationScopeSettings(
      query: (request) async =>
          Map.of(server[(request['scope'] as Map)['@type']]!),
      isCurrent: () => true,
      onWriteFailure: () => fail('unexpected write failure'),
    );
    await fresh.load(scopes);
    expect(fresh.settings('private')!['sound_id'], -1);
    fresh.dispose();
  });

  test(
    'old update cannot override pending sound; unrelated fields refresh',
    () async {
      await settings.load(scopes);
      final entered = Completer<void>();
      final release = Completer<void>();
      beforeWrite = (_) async {
        entered.complete();
        await release.future;
      };
      final write = settings.setOverrides({
        'private': {'sound_id': -1},
      });
      await entered.future;
      settings.accept('private', {...server['private']!, 'mute_for': 123});
      expect(settings.settings('private')!['sound_id'], -1);
      expect(settings.settings('private')!['mute_for'], 123);
      release.complete();
      await write;
      expect(settings.settings('private')!['sound_id'], -1);
    },
  );

  test('rapid toggles coalesce, only latest desired fields win', () async {
    await settings.load(scopes);
    final entered = Completer<void>();
    final release = Completer<void>();
    beforeWrite = (_) async {
      if (!entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    };
    final first = settings.setOverrides({
      'private': {'sound_id': -1},
    });
    await entered.future;
    final second = settings.setOverrides({
      'private': {'sound_id': 0},
    });
    final third = settings.setOverrides({
      'private': {'sound_id': -1, 'show_preview': true},
    });
    release.complete();
    await Future.wait([first, second, third]);
    expect(writes, hasLength(2));
    expect(server['private']!['sound_id'], -1);
    expect(server['private']!['show_preview'], true);
  });

  test(
    'leaving page flushes accepted batch without notifying disposed UI',
    () async {
      await settings.load(scopes);
      final write = settings.setOverrides({
        for (final scope in scopes) scope: {'sound_id': -1},
      });
      settings.dispose();
      disposed = true;
      await write;
      expect(writes, hasLength(3));
      expect(server.values.every((value) => value['sound_id'] == -1), isTrue);
      expect(failures, 0);
    },
  );

  test('batch write failures reload actual state and report once', () async {
    await settings.load(scopes);
    beforeWrite = (_) async => throw StateError('offline');
    await settings.setOverrides({
      for (final scope in scopes) scope: {'sound_id': -1},
    });
    expect(failures, 1);
    for (final scope in scopes) {
      expect(settings.settings(scope)!['sound_id'], 0);
    }
  });

  test(
    'account switch discards old results and prevents queued writes',
    () async {
      await settings.load(scopes);
      final entered = Completer<void>();
      final release = Completer<void>();
      beforeWrite = (_) async {
        entered.complete();
        await release.future;
      };
      final write = settings.setOverrides({
        for (final scope in scopes) scope: {'sound_id': -1},
      });
      await entered.future;
      current = false;
      var notifications = 0;
      settings.addListener(() => notifications++);
      release.complete();
      await write;
      settings.accept('private', {'sound_id': 42});
      expect(notifications, 0);
      expect(writes, hasLength(1));
      expect(failures, 0);
    },
  );
}
