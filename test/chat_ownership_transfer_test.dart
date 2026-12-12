import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_ownership_transfer.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    TdClient client,
    ValueChanged<bool> onResult, {
    bool isChannel = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                onResult(
                  await confirmChatOwnershipTransfer(
                    context,
                    client: client,
                    slot: 0,
                    clientId: 10,
                    chatId: -100123,
                    userId: 20,
                    userName: 'Alice',
                    isChannel: isChannel,
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        isChannel ? 'Transfer Channel Ownership' : 'Transfer Group Ownership',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Alice'), findsOneWidget);
    await tester.tap(find.text('Transfer Ownership'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows wait time without requesting the password', (
    tester,
  ) async {
    final methods = <Object?>[];
    final client = TdClient.forTesting(
      clients: {0: 10},
      query: (request, _) async {
        methods.add(request['@type']);
        return {
          '@type': 'canTransferOwnershipResultSessionTooFresh',
          'retry_after': 61,
        };
      },
    );
    await open(tester, client, (_) {}, isChannel: true);
    expect(find.textContaining('2 minutes'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(methods, ['canTransferOwnership']);
  });

  testWidgets('does not submit after the active account changes', (
    tester,
  ) async {
    final methods = <Object?>[];
    final client = TdClient.forTesting(
      clients: {0: 10, 1: 11},
      query: (request, _) async {
        methods.add(request['@type']);
        return {'@type': 'canTransferOwnershipResultOk'};
      },
    );
    await open(tester, client, (_) {});
    await tester.enterText(find.byType(TextField), 'password');
    await tester.pump();
    client.activateForTesting(1);
    await tester.tap(find.text('Transfer Ownership'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The active account changed'), findsOneWidget);
    expect(methods, ['canTransferOwnership']);
  });

  for (final (stage, failure, expected) in [
    (
      'transferChatOwnership',
      TdError({'code': 400, 'message': 'USER_NOT_MUTUAL_CONTACT'}),
      'must be mutual contacts',
    ),
    (
      'transferChatOwnership',
      TdError({'code': 403, 'message': 'USER_PRIVACY_RESTRICTED'}),
      'privacy settings block',
    ),
    (
      'transferChatOwnership',
      TdError({'code': 400, 'message': 'NEW_TELEGRAM_REASON'}),
      'NEW_TELEGRAM_REASON',
    ),
    (
      'transferChatOwnership',
      TdError({'code': 400, 'message': 'TEST_PASSWORD'}),
      'Telegram error 400',
    ),
    (
      'getChatMember',
      TimeoutException('Timed out'),
      'The transfer request was not sent',
    ),
    (
      'transferChatOwnership',
      TimeoutException('Timed out'),
      'Telegram did not confirm the result in time',
    ),
  ]) {
    testWidgets('shows the specific error for $stage: $expected', (
      tester,
    ) async {
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (request, _) async {
          if (request['@type'] == stage) throw failure;
          return switch (request['@type']) {
            'canTransferOwnership' => {'@type': 'canTransferOwnershipResultOk'},
            'getChatMember' => {
              'status': {'@type': 'chatMemberStatusAdministrator'},
            },
            _ => throw StateError('Unexpected request'),
          };
        },
      );
      await open(tester, client, (_) {});
      await tester.enterText(find.byType(TextField), 'TEST_PASSWORD');
      await tester.pump();
      await tester.tap(find.text('Transfer Ownership'));
      await tester.pumpAndSettle();
      expect(find.textContaining(expected), findsOneWidget);
      expect(find.textContaining('TEST_PASSWORD'), findsNothing);
    });
  }

  testWidgets('keeps password private in the UI and allows a corrected retry', (
    tester,
  ) async {
    final passwords = <String>[];
    bool? result;
    final client = TdClient.forTesting(
      clients: {0: 10},
      query: (request, clientId) async {
        expect(clientId, 10);
        switch (request['@type']) {
          case 'canTransferOwnership':
            return {'@type': 'canTransferOwnershipResultOk'};
          case 'getChatMember':
            return {
              'status': {'@type': 'chatMemberStatusAdministrator'},
            };
          case 'transferChatOwnership':
            expect(request['chat_id'], -100123);
            expect(request['user_id'], 20);
            passwords.add(request['password'] as String);
            if (passwords.length == 1) {
              throw TdError({'code': 400, 'message': 'PASSWORD_HASH_INVALID'});
            }
            return {'@type': 'ok'};
          default:
            throw StateError('Unexpected query');
        }
      },
    );
    await open(tester, client, (value) => result = value);
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tester.enterText(field, 'wrong');
    await tester.pump();
    await tester.tap(find.text('Transfer Ownership'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect password. Try again.'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.enterText(field, ' corrected ');
    await tester.pump();
    await tester.tap(find.text('Transfer Ownership'));
    await tester.pumpAndSettle();
    expect(passwords, ['wrong', ' corrected ']);
    expect(result, isTrue);
  });
}
