import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/call/group/group_call_manager.dart';
import 'package:navo/call/group/group_call_ui.dart';
import 'package:navo/l10n/app_localizations.dart';

import 'group_call_test.dart' show FakeEngine, participant;

void main() {
  testWidgets(
    'a full video chat allows switching an active camera but blocks a new one',
    (tester) async {
      final engine = FakeEngine();
      engine.results['listCameraDevices'] = [
        {'id': 'external', 'name': 'USB camera'},
      ];
      final requests = <String>[];
      final manager =
          GroupCallManager(
              engine: engine,
              coordinator: CallSessionCoordinator(),
              query: (request, _) async {
                requests.add(request['@type'] as String);
                return {};
              },
            )
            ..phase = GroupCallPhase.connected
            ..groupCallId = 5
            ..videoEnabled = true;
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
      manager.handleUpdate({
        '@type': 'updateGroupCall',
        'group_call': {
          ...manager.store.call,
          'id': 5,
          'can_enable_video': false,
        },
      });
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.cameraswitch), findsOneWidget);
      await tester.tap(find.byIcon(Icons.cameraswitch));
      // The call controls keep animating a busy indicator until a device is
      // selected. Advance the sheet animation without waiting for idle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('USB camera'));
      await tester.pumpAndSettle();
      expect(engine.calls, ['listCameraDevices', 'selectCamera']);
      expect(engine.arguments.last, {'deviceId': 'external'});
      expect(manager.videoEnabled, isTrue);
      expect(requests, isNot(contains('toggleGroupCallIsMyVideoEnabled')));

      await tester.tap(find.byIcon(Icons.videocam));
      await tester.pumpAndSettle();
      expect(manager.videoEnabled, isFalse);
      expect(find.byIcon(Icons.cameraswitch), findsNothing);
      expect(find.byIcon(Icons.videocam_off), findsNothing);
      await expectLater(manager.selectCamera('external'), throwsStateError);
      expect(engine.calls.where((c) => c == 'selectCamera'), hasLength(1));

      await tester.pumpWidget(const SizedBox());
      manager.phase = GroupCallPhase.ended;
      manager.dispose();
      unawaited(engine.stream.close());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
