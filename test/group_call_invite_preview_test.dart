import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/group/conference_invite.dart';

void main() {
  for (final action in ['cancel', 'switch', 'copy']) {
    testWidgets('independent conference preview · $action', (tester) async {
      final changes = StreamController<int>.broadcast();

      final calls = <String>[];
      final copied = <String>[];
      const link = 'tg:call?slug=fixture';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add(call.arguments['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      var current = true;
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      var complete = false;
      unawaited(
        showConferencePreview(
          tester.element(find.byType(Scaffold)),
          link,
          clientId: 4,
          current: () => current,
          accountChanges: changes.stream,
          query: (request, client) async {
            expectSync(client, 4);
            calls.add(request['@type'] as String);
            switch (request['@type']) {
              case 'getGroupCallParticipants':
                expectSync(request['input_group_call'], {
                  '@type': 'inputGroupCallLink',
                  'link': link,
                });
                return {
                  'total_count': 1,
                  'participant_ids': [
                    {'@type': 'messageSenderUser', 'user_id': 77},
                  ],
                };
              case 'getUser':
                expectSync(request['user_id'], 77);
                return {'first_name': 'Ada'};
              case 'getInternalLink':
                expectSync(request['is_http'], true);
                expectSync(request['type'], {
                  '@type': 'internalLinkTypeGroupCall',
                  'invite_link': link,
                });
                return {'url': 'https://t.me/call/fixture'};
              default:
                fail('Unexpected request');
            }
          },
        ).then((_) => complete = true),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ada'), findsOneWidget);
      expect(copied, isEmpty);
      expect(calls, ['getGroupCallParticipants', 'getUser']);
      if (action == 'switch') {
        current = false;
        changes.add(8);
        await tester.pumpAndSettle();
        expect(find.text('Ada'), findsNothing);
        expect(find.text('Copy invite link'), findsNothing);
        await tester.tap(find.byType(CloseButton));
      } else {
        await tester.tap(
          find.text(action == 'copy' ? 'Copy invite link' : 'Cancel'),
        );
      }
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Conference invitation'), findsNothing);
      expect(changes.hasListener, isFalse);
      expect(complete, isTrue);
      unawaited(changes.close());
      expect(copied, [if (action == 'copy') 'https://t.me/call/fixture']);
      expect(calls, [
        'getGroupCallParticipants',
        'getUser',
        if (action == 'copy') 'getInternalLink',
      ]);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });
  }
}
