import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/entity_name_line.dart';
import 'package:navo/components/photo_avatar.dart';
import 'package:navo/profile/peer_profile/similar_channels_tab.dart';

Map<String, dynamic> chat(int id) => {
  'id': id,
  'title': '频道 $id',
  'type': {
    '@type': 'chatTypeSupergroup',
    'supergroup_id': -id,
    'is_channel': true,
  },
};

void main() {
  test('parses real title, small avatar, count, badges and membership', () {
    final model = SimilarChannelTileModel.fromTd(
      {
        ...chat(-10),
        'photo': {
          'small': {'id': 7},
        },
      },
      {
        'member_count': 1234,
        'is_verified': true,
        'status': {'@type': 'chatMemberStatusMember'},
      },
    );
    expect(model.title, '频道 -10');
    expect(model.photo?.id, 7);
    expect(model.subscriberCount, 1234);
    expect(model.isVerified, isTrue);
    expect(model.isJoined, isTrue);
    expect(
      SimilarChannelTileModel.fromTd(chat(-10), {
        'member_count': 0,
      }).subscriberCount,
      isNull,
    );
  });

  test(
    'deduplicates and preserves server order despite out of order completion',
    () async {
      final first = Completer<Map<String, dynamic>>();
      final controller = SimilarChannelsController(
        loadIds: () async => [-1, -2, -1, 0],
        loadChat: (id) => id == -1 ? first.future : Future.value(chat(id)),
        loadGroup: (_) async => {},
        isCurrent: () => true,
      );
      final loading = controller.load();
      await Future<void>.delayed(Duration.zero);
      expect(controller.visibleIds, [-2]);
      first.complete(chat(-1));
      await loading;
      expect(controller.visibleIds, [-1, -2]);
      controller.dispose();
    },
  );

  test(
    'partial retry retains good rows and only requests failed ids',
    () async {
      var fail = true;
      final calls = <int>[];
      var idsCalls = 0;
      final controller = SimilarChannelsController(
        loadIds: () async {
          idsCalls++;
          return [-1, -2];
        },
        loadChat: (id) async {
          calls.add(id);
          if (id == -2 && fail) throw StateError('offline');
          return chat(id);
        },
        loadGroup: (_) async => {},
        isCurrent: () => true,
      );
      await controller.load();
      final retained = controller.rows[-1];
      expect(controller.visibleIds, [-1]);
      expect(controller.hasFailures, isTrue);
      fail = false;
      await controller.load();
      expect(controller.visibleIds, [-1, -2]);
      expect(controller.rows[-1], same(retained));
      expect(calls, [-1, -2, -2]);
      expect(idsCalls, 1);
      expect(controller.hasFailures, isFalse);
      controller.dispose();
    },
  );

  test(
    'account change stops pending results and subsequent group requests',
    () async {
      var current = true;
      var groupCalls = 0;
      final pending = Completer<Map<String, dynamic>>();
      final controller = SimilarChannelsController(
        loadIds: () async => [-1],
        loadChat: (_) => pending.future,
        loadGroup: (_) async {
          groupCalls++;
          return {};
        },
        isCurrent: () => current,
      );
      final loading = controller.load();
      await Future<void>.delayed(Duration.zero);
      current = false;
      pending.complete(chat(-1));
      await loading;
      expect(controller.rows, isEmpty);
      expect(groupCalls, 0);
      controller.dispose();
    },
  );

  test(
    'disposal ignores late results and limits concurrent work to six',
    () async {
      final pending = Completer<Map<String, dynamic>>();
      var started = 0;
      final controller = SimilarChannelsController(
        loadIds: () async => List.generate(20, (i) => -i - 1),
        loadChat: (_) {
          started++;
          return pending.future;
        },
        loadGroup: (_) async => {},
        isCurrent: () => true,
      );
      final loading = controller.load();
      await Future<void>.delayed(Duration.zero);
      expect(started, 6);
      controller.dispose();
      pending.complete(chat(-1));
      await loading;
      expect(controller.rows, isEmpty);
      expect(started, 6);
    },
  );

  testWidgets(
    'real rows render without arrows at large text scale, updates stay local',
    (tester) async {
      final controller = SimilarChannelsController(
        loadIds: () async => [-1, -2],
        loadChat: (id) async => chat(id),
        loadGroup: (_) async => {'member_count': 1234, 'is_verified': true},
        isCurrent: () => true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
            child: Scaffold(
              body: SimilarChannelsTab(chatId: -99, controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PhotoAvatar), findsNWidgets(2));
      expect(find.byType(EntityNameLine), findsNWidgets(2));
      expect(find.text('频道 -1'), findsOneWidget);
      expect(find.text('Channel'), findsNothing);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      expect(tester.widget<ListView>(find.byType(ListView)).primary, isTrue);
      var listNotifications = 0;
      controller.addListener(() => listNotifications++);
      controller.update({...chat(-1), 'title': '更新名称'}, {'member_count': 4321});
      await tester.pump();
      expect(find.text('更新名称'), findsOneWidget);
      expect(listNotifications, 0);
      expect(tester.takeException(), isNull);
      controller.update(
        {
          ...chat(-1),
          'title': '很长的频道名称 Long channel title with many words 频道名称',
        },
        {'is_scam': true},
      );
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
            child: Scaffold(
              body: SimilarChannelsTab(chatId: -99, controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widgetList<EntityNameLine>(find.byType(EntityNameLine))
            .first
            .isScam,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  test(
    'complete failure retries and group failure preserves a usable name',
    () async {
      var failIds = true;
      var failGroup = true;
      final controller = SimilarChannelsController(
        loadIds: () async {
          if (failIds) throw StateError('offline');
          return [-1];
        },
        loadChat: (id) async => chat(id),
        loadGroup: (_) async {
          if (failGroup) throw StateError('offline');
          return {'member_count': 40};
        },
        isCurrent: () => true,
      );
      await controller.load();
      expect(controller.failed, isTrue);
      failIds = false;
      await controller.load();
      expect(controller.rows[-1]!.value.title, '频道 -1');
      expect(controller.hasFailures, isTrue);
      failGroup = false;
      await controller.load();
      expect(controller.rows[-1]!.value.subscriberCount, 40);
      expect(controller.hasFailures, isFalse);
      controller.dispose();
    },
  );
}
