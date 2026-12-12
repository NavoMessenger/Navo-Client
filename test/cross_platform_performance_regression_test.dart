import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:navo/channels/dms_chat_detection.dart';
import 'package:navo/community_passport/community_badge_palette.dart';
import 'package:navo/platform/download_foreground_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'changing Android progress coalesces with a final trailing update',
    (tester) async {
      var now = DateTime(2026);
      final calls = <(String, int?)>[];
      final bridge = DownloadProgressBridge(
        now: () => now,
        send: (method, payload) async =>
            calls.add((method, payload?['downloaded'])),
      );
      await bridge.sync(const DownloadProgressSnapshot(1, 0, 0, 100));
      for (var i = 1; i <= 50; i++) {
        await bridge.sync(DownloadProgressSnapshot(1, 0, i, 100));
      }
      expect(calls, [('start', 0)]);
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(calls, [('start', 0), ('update', 50)]);
      await bridge.sync(const DownloadProgressSnapshot(0, 0, 100, 100));
      expect(calls.last.$1, 'stop');
      await tester.pump(const Duration(seconds: 2));
      expect(calls, [('start', 0), ('update', 50), ('stop', null)]);
    },
  );
  test(
    'native requests serialize and stop wins over queued progress',
    () async {
      final gate = Completer<void>();
      final calls = <String>[];
      final bridge = DownloadProgressBridge(
        send: (method, _) async {
          calls.add(method);
          if (method == 'start') await gate.future;
        },
      );
      final start = bridge.sync(const DownloadProgressSnapshot(1, 0, 1, 100));
      unawaited(bridge.sync(const DownloadProgressSnapshot(1, 0, 50, 100)));
      unawaited(bridge.sync(const DownloadProgressSnapshot(0, 0, 100, 100)));
      expect(calls, ['start']);
      gate.complete();
      await start;
      expect(calls, ['start', 'stop']);
    },
  );
  test('macOS sends only activity transitions, not byte progress', () async {
    final calls = <String>[];
    final bridge = DownloadProgressBridge(
      transitionsOnly: true,
      send: (method, _) async => calls.add(method),
    );
    for (var i = 0; i < 50; i++) {
      await bridge.sync(DownloadProgressSnapshot(i % 3 + 1, 0, i, 100));
    }
    await bridge.sync(const DownloadProgressSnapshot(0, 1, 0, 100));
    await bridge.sync(const DownloadProgressSnapshot(0, 0, 0, 100));
    expect(calls, ['start', 'stop']);
  });
  test('a rejected native start remains retryable', () async {
    var attempts = 0;
    final bridge = DownloadProgressBridge(
      send: (_, _) async {
        if (++attempts == 1) throw PlatformException(code: 'rejected');
      },
    );
    await bridge.sync(const DownloadProgressSnapshot(1, 0, 0, 100));
    await bridge.sync(const DownloadProgressSnapshot(1, 0, 0, 100));
    expect(attempts, 2);
    await bridge.sync(const DownloadProgressSnapshot(0, 0, 0, 100));
  });
  test('palette worker preserves the three dominant colors', () async {
    final artwork = image.Image(width: 96, height: 32);
    for (var y = 0; y < artwork.height; y++) {
      for (var x = 0; x < artwork.width; x++) {
        artwork.setPixelRgb(
          x,
          y,
          x < 48 ? 220 : 0,
          x >= 48 && x < 80 ? 180 : 0,
          x >= 80 ? 200 : 0,
        );
      }
    }
    expect(
      await extractCommunityBadgePalette(
        Uint8List.fromList(image.encodePng(artwork)),
      ),
      ['#DC0000', '#00B400', '#0000C8'],
    );
    expect(await extractCommunityBadgePalette(Uint8List(0)), isNull);
  });
  test('DM routing retries failures and observes membership changes', () async {
    var attempts = 0;
    var status = 'chatMemberStatusAdministrator';
    Future<Map<String, dynamic>> chat(int _) async {
      if (++attempts == 1) throw StateError('network');
      return {
        'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 7},
      };
    }

    Future<Map<String, dynamic>> group(int _) async => {
      'is_direct_messages_group': true,
      'status': {'@type': status},
    };
    Future<bool> resolve() => isAdministeredDirectMessagesGroup(
      42,
      getChat: chat,
      getSupergroup: group,
      scopeRevision: () => 0,
    );
    expect(await resolve(), false);
    expect(await resolve(), true);
    status = 'chatMemberStatusMember';
    expect(await resolve(), false);
  });
  test('DM routing discards late results after an A/B/A switch', () async {
    var revision = 0;
    final group = Completer<Map<String, dynamic>>();
    final pending = isAdministeredDirectMessagesGroup(
      42,
      getChat: (_) async => {
        'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 7},
      },
      getSupergroup: (_) => group.future,
      scopeRevision: () => revision,
    );
    await Future<void>.delayed(Duration.zero);
    revision += 2;
    group.complete({
      'is_direct_messages_group': true,
      'status': {'@type': 'chatMemberStatusCreator'},
    });
    expect(await pending, false);
  });
}
