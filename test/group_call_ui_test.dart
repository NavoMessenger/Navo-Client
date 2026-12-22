import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/call/group/group_call_manager.dart';
import 'package:navo/call/group/group_call_ui.dart';
import 'package:navo/components/glass_popup_menu.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'l10n_completeness_test.dart' show localeTables;
import 'group_call_test.dart' show FakeEngine, participant;

void main() {
  group('chat group call banner state', () {
    const now = 2_000;

    test('chat update clears the banner when TDLib removes the call', () {
      expect(
        reduceChatGroupCallBannerCallId(
          currentCallId: 88,
          chatId: 50,
          update: {
            '@type': 'updateChatVideoChat',
            'chat_id': 50,
            'video_chat': {
              '@type': 'videoChat',
              'group_call_id': 0,
              'has_participants': false,
            },
          },
        ),
        0,
      );
    });

    test('ended group call clears both group and channel banners', () {
      final update = <String, dynamic>{
        '@type': 'updateGroupCall',
        'group_call': {
          '@type': 'groupCall',
          'id': 88,
          'is_active': false,
          'scheduled_start_date': 0,
        },
      };
      for (final chatId in [50, 60]) {
        expect(
          reduceChatGroupCallBannerCallId(
            currentCallId: 88,
            chatId: chatId,
            update: update,
          ),
          0,
        );
      }
      expect(endedGroupCallIdFromUpdate(update), 88);
    });

    test('scheduled and unrelated calls keep the banner', () {
      for (final scheduledStart in [now - 300, now + 300]) {
        expect(
          reduceChatGroupCallBannerCallId(
            currentCallId: 88,
            chatId: 50,
            update: {
              '@type': 'updateGroupCall',
              'group_call': {
                '@type': 'groupCall',
                'id': 88,
                'is_active': false,
                'scheduled_start_date': scheduledStart,
              },
            },
          ),
          88,
        );
      }
      expect(
        reduceChatGroupCallBannerCallId(
          currentCallId: 88,
          chatId: 50,
          update: {
            '@type': 'updateGroupCall',
            'group_call': {
              '@type': 'groupCall',
              'id': 99,
              'is_active': false,
              'scheduled_start_date': 0,
            },
          },
        ),
        88,
      );
    });
  });

  for (final exit in [false, true]) {
    testWidgets(
      'mobile share can ${exit ? 'leave' : 'cancel'} during consent',
      (tester) async {
        final engine = FakeEngine();
        final barrier = engine.barriers['prepareScreenShare'] =
            Completer<void>();
        engine.results['prepareScreenShare'] = true;
        final manager = GroupCallManager(
          engine: engine,
          coordinator: CallSessionCoordinator(),
          query: (_, _) async => {},
        );
        manager.phase = GroupCallPhase.connected;
        manager.groupCallId = 8;
        manager.store.updateCall({
          'can_enable_video': true,
          'loaded_all_participants': true,
        });
        manager.store.updateParticipant(
          participant(7, 'a', self: true)..['can_unmute_self'] = true,
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: ListenableBuilder(
              listenable: manager,
              builder: (_, _) => GroupCallScreen(manager: manager),
            ),
          ),
        );
        await tester.tap(find.byIcon(Icons.screen_share));
        await tester.pump();
        expect(engine.calls.last, 'prepareScreenShare');
        await tester.tap(
          find.byIcon(exit ? Icons.call_end : Icons.stop_screen_share),
        );
        await tester.pump(const Duration(milliseconds: 1));
        expect(engine.calls, contains(exit ? 'stop' : 'stopScreenShare'));
        barrier.complete();
        await tester.pumpAndSettle();
        expect(engine.calls, isNot(contains('initPresentation')));
        await tester.pumpWidget(const SizedBox());
        manager.phase = GroupCallPhase.ended;
        manager.dispose();
        await engine.stream.close();
      },
    );
  }

  testWidgets('participant list loads the next page without a button', (
    tester,
  ) async {
    final engine = FakeEngine();
    var loads = 0;
    late final GroupCallManager manager;
    manager = GroupCallManager(
      engine: engine,
      coordinator: CallSessionCoordinator(),
      query: (request, _) async {
        if (request['@type'] == 'loadGroupCallParticipants') {
          loads++;
          manager.store.updateCall({'loaded_all_participants': true});
          manager.changed();
        }
        return {};
      },
    );
    manager.phase = GroupCallPhase.connected;
    manager.groupCallId = 8;
    manager.store.updateCall({'loaded_all_participants': false});
    manager.store.updateParticipant(participant(7, 'a', self: true));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: ListenableBuilder(
          listenable: manager,
          builder: (_, _) => GroupCallScreen(manager: manager),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('Load more'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    manager.phase = GroupCallPhase.ended;
    manager.dispose();
    await engine.stream.close();
  });

  testWidgets('host chooses leaving alone or ending for everyone', (
    tester,
  ) async {
    for (final endAll in [false, true]) {
      final engine = FakeEngine();
      final requests = <String>[];
      final manager = GroupCallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        query: (request, _) async {
          requests.add(request['@type'] as String);
          return {};
        },
      );
      manager.phase = GroupCallPhase.connected;
      manager.groupCallId = 8;
      manager.store.updateCall({
        'can_be_managed': true,
        'loaded_all_participants': true,
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => leaveGroupCallFromUi(context, manager),
              child: const Text('Exit'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(endAll ? 'End for everyone' : 'Leave only'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(requests.contains('endGroupCall'), endAll);
      expect(requests, contains('leaveGroupCall'));
      await tester.pumpWidget(const SizedBox());
      manager.dispose();
      await engine.stream.close();
    }
  });

  testWidgets('ordinary participant leaves immediately', (tester) async {
    final engine = FakeEngine();
    final requests = <String>[];
    final manager = GroupCallManager(
      engine: engine,
      coordinator: CallSessionCoordinator(),
      query: (request, _) async {
        requests.add(request['@type'] as String);
        return {};
      },
    );
    manager.phase = GroupCallPhase.connected;
    manager.groupCallId = 8;
    manager.store.updateCall({'can_be_managed': false});
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => leaveGroupCallFromUi(context, manager),
            child: const Text('Exit'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Exit'));
    await tester.pumpAndSettle();
    expect(find.text('Leave only'), findsNothing);
    expect(requests, ['leaveGroupCall']);
    await tester.pumpWidget(const SizedBox());
    manager.dispose();
    await engine.stream.close();
  });

  testWidgets('local screen preview and hand state are visible', (
    tester,
  ) async {
    final engine = FakeEngine();
    final manager = GroupCallManager(
      engine: engine,
      coordinator: CallSessionCoordinator(),
      query: (_, _) async => {},
    );
    manager.phase = GroupCallPhase.connected;
    manager.sharing = true;
    manager.store.updateCall({'loaded_all_participants': true});
    manager.store.updateParticipant(participant(7, 'a', self: true));
    manager.textures['local_screen'] = {
      'textureId': 123,
      'width': 1280,
      'height': 720,
    };
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: ListenableBuilder(
          listenable: manager,
          builder: (_, _) => GroupCallScreen(manager: manager),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('group-local-screen-preview')),
      findsOneWidget,
    );
    expect(find.byType(Texture), findsOneWidget);
    await tester.tap(find.byIcon(Icons.front_hand_outlined));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.front_hand), findsOneWidget);
    expect(manager.handRaised, true);
    await tester.tap(find.byIcon(Icons.front_hand));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.front_hand_outlined), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    manager.phase = GroupCallPhase.ended;
    manager.dispose();
    await engine.stream.close();
  });
  testWidgets(
    'channel listener gains publishing controls only after allowed to speak',
    (tester) async {
      final engine = FakeEngine();
      final manager = GroupCallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {},
      );
      manager.phase = GroupCallPhase.connected;
      manager.groupCallId = 5;
      manager.store.updateCall({
        'can_enable_video': true,
        'can_be_managed': false,
        'loaded_all_participants': true,
      });
      manager.store.updateParticipant(
        participant(7, 'a', self: true)
          ..['can_unmute_self'] = false
          ..['is_muted_for_all_users'] = true,
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: ListenableBuilder(
            listenable: manager,
            builder: (_, _) => GroupCallScreen(manager: manager),
          ),
        ),
      );
      expect(find.byIcon(Icons.mic_off), findsNothing);
      expect(find.byIcon(Icons.videocam_off), findsNothing);
      expect(find.byIcon(Icons.screen_share), findsNothing);
      expect(find.byIcon(Icons.front_hand_outlined), findsOneWidget);
      await tester.tap(find.byType(GlassPopupMenu<String>));
      await tester.pumpAndSettle();
      expect(find.text('Invite'), findsNothing);
      expect(find.text('Title'), findsNothing);
      expect(find.text('Record'), findsNothing);
      await tester.tapAt(const Offset(10, 600));
      await tester.pumpAndSettle();
      manager.handleUpdate({
        '@type': 'updateGroupCallParticipant',
        'group_call_id': 5,
        'participant': participant(7, 'a', self: true)
          ..['can_unmute_self'] = true
          ..['is_muted_for_all_users'] = true,
      });
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.mic_off), findsOneWidget);
      expect(find.byIcon(Icons.videocam_off), findsOneWidget);
      expect(find.text('Title'), findsNothing);
      manager.handleUpdate({
        '@type': 'updateGroupCallParticipant',
        'group_call_id': 5,
        'participant': participant(7, 'a', self: true)
          ..['can_unmute_self'] = false
          ..['is_muted_for_all_users'] = true,
      });
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.mic_off), findsNothing);
      expect(find.byIcon(Icons.videocam_off), findsNothing);
      await tester.pumpWidget(const SizedBox());
      manager.phase = GroupCallPhase.ended;
      manager.dispose();
      await engine.stream.close();
    },
  );
  testWidgets('saving a focused title survives the dialog exit animation', (
    tester,
  ) async {
    final engine = FakeEngine();
    final requests = <Map<String, dynamic>>[];
    late final GroupCallManager manager;
    manager = GroupCallManager(
      engine: engine,
      coordinator: CallSessionCoordinator(),
      query: (request, _) async {
        requests.add(request);
        if (request['@type'] == 'setVideoChatTitle') {
          manager.title = request['title'] as String;
          manager.changed();
        }
        return {};
      },
    );
    manager.phase = GroupCallPhase.connected;
    manager.title = 'Original';
    manager.store.updateCall({
      'can_be_managed': true,
      'loaded_all_participants': true,
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: ListenableBuilder(
          listenable: manager,
          builder: (_, _) => GroupCallScreen(manager: manager),
        ),
      ),
    );
    await tester.tap(find.byType(GlassPopupMenu<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 32));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Acceptance');
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(manager.title, 'Acceptance');
    expect(requests.single['@type'], 'setVideoChatTitle');
    expect(manager.phase, GroupCallPhase.connected);
    await tester.pumpWidget(const SizedBox());
    manager.phase = GroupCallPhase.ended;
    manager.dispose();
    await engine.stream.close();
  });
  testWidgets('capability failure is visible in a panel without a Scaffold', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                groupCallError(context, StateError('media_unavailable')),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text(AppStrings.t('groupCallError_media_unavailable')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });
  test('group call controls resolve in every supported language', () {
    final keys = localeTables['en']!.keys
        .where((key) => key.startsWith('groupCall'))
        .toSet();
    expect(keys.length, greaterThanOrEqualTo(64));
    for (final table in localeTables.values)
      expect(table.keys.toSet().containsAll(keys), true);
  });
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    testWidgets('call screen fits $size with pinned presentation', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = FakeEngine();
      final manager = GroupCallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {'first_name': 'Test'},
      );
      manager.phase = GroupCallPhase.connected;
      manager.title = 'Video chat';
      manager.store.updateCall({'loaded_all_participants': true});
      for (var i = 1; i <= 4; i++)
        manager.store.updateParticipant(participant(i, '$i', screen: i == 1));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: GroupCallScreen(manager: manager),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final minimize = gc(
        tester.element(find.byType(GroupCallScreen)),
        'Minimize',
      );
      await tester.tap(find.byTooltip(minimize));
      expect(manager.expanded, false);
      expect(manager.phase, GroupCallPhase.connected);
      await tester.pumpWidget(const SizedBox());
      manager.phase = GroupCallPhase.ended;
      manager.dispose();
      await engine.stream.close();
    });
  }
  testWidgets('RTMP viewer has no mic, camera, raise hand or screen sharing', (
    tester,
  ) async {
    final engine = FakeEngine();
    final manager = GroupCallManager(
      engine: engine,
      coordinator: CallSessionCoordinator(),
      query: (_, _) async => {},
    );
    manager.phase = GroupCallPhase.connected;
    manager.store.updateCall({'is_rtmp_stream': true});
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: GroupCallScreen(manager: manager),
      ),
    );
    expect(find.byIcon(Icons.mic_off), findsNothing);
    expect(find.byIcon(Icons.videocam_off), findsNothing);
    expect(find.byIcon(Icons.front_hand), findsNothing);
    expect(find.byIcon(Icons.screen_share), findsNothing);
    expect(find.byIcon(Icons.call_end), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    manager.phase = GroupCallPhase.ended;
    manager.dispose();
    await engine.stream.close();
  });
}
