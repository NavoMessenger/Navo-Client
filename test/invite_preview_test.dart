import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_ui_controller.dart';
import 'package:navo/chat/invite_preview.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  const scope = (slot: 1, clientId: 7, generation: 2, chatId: -1009);
  const native = 'https://t.me/+-ExampleHash_aB';
  late InvitePreviews previews;
  setUp(() => previews = InvitePreviews());
  tearDown(() => previews.forget(scope));

  for (final domain in ['navo.social', 't.me']) {
    test(
      '$domain preview with a known chat id joins with the checked invite',
      () async {
        final calls = <Map<String, dynamic>>[];
        Future<Map<String, dynamic>> query(Map<String, dynamic> request) async {
          calls.add(request);
          return calls.length == 1
              ? {'chat_id': scope.chatId}
              : {'id': scope.chatId};
        }

        final checked = await checkInvite(
          'https://$domain/+-ExampleHash_aB',
          query,
        );
        expect(checked.info['chat_id'], scope.chatId);
        previews.remember(scope, checked.url, approval: false);
        expect(await previews.join(scope, query), isTrue);
        expect(calls, [
          {'@type': 'checkChatInviteLink', 'invite_link': native},
          {'@type': 'joinChatByInviteLink', 'invite_link': native},
        ]);
        expect(previews.approval(scope), isNull);
      },
    );
  }

  test(
    'unrelated chats, accounts and recovery generations use joinChat',
    () async {
      previews.remember(scope, native, approval: true);
      for (final other in [
        (slot: 2, clientId: 7, generation: 2, chatId: -1009),
        (slot: 1, clientId: 8, generation: 2, chatId: -1009),
        (slot: 1, clientId: 7, generation: 3, chatId: -1009),
        (slot: 1, clientId: 7, generation: 2, chatId: -1010),
      ]) {
        await previews.join(other, (request) async {
          expect(request, {'@type': 'joinChat', 'chat_id': other.chatId});
          return {'@type': 'ok'};
        });
      }
      expect(previews.approval(scope), isTrue);
    },
  );

  test('pending approval never grants membership', () async {
    previews.remember(scope, native, approval: true);
    final joined = await previews.join(
      scope,
      (_) async =>
          throw TdError({'code': 400, 'message': 'INVITE_REQUEST_SENT'}),
    );
    expect(joined, isFalse);
    expect(previews.approval(scope), isTrue);
  });

  test(
    'expired link reports a localized error and a fresh link can retry',
    () async {
      previews.remember(scope, native, approval: false);
      final error = TdError({'code': 400, 'message': 'INVITE_HASH_EXPIRED'});
      await expectLater(
        previews.join(scope, (_) async => throw error),
        throwsA(same(error)),
      );
      expect(inviteJoinNotice(error), AppStringKeys.resourceInviteInvalid);
      const fresh = 'https://t.me/+Fresh';
      previews.remember(scope, fresh, approval: false);
      expect(
        await previews.join(scope, (request) async {
          expect(request['invite_link'], fresh);
          throw TdError({'code': 400, 'message': 'USER_ALREADY_PARTICIPANT'});
        }),
        isTrue,
      );
    },
  );

  test('completion of an old request does not clear a newer preview', () async {
    previews.remember(scope, native, approval: false);
    final pending = Completer<Map<String, dynamic>>();
    final first = previews.join(scope, (_) => pending.future);
    previews.remember(scope, 'https://t.me/+second', approval: true);
    pending.complete({'id': scope.chatId});
    await first;
    expect(previews.approval(scope), isTrue);
  });

  test(
    'private preview refreshes on busy, pending and membership transitions',
    () {
      final ui = ChatViewUiController();
      addTearDown(ui.dispose);
      var changes = 0;
      ui.addListener(() => changes++);
      void update({
        bool visible = true,
        bool joining = false,
        bool requested = false,
      }) => ui.updateJoinPreview(
        visible: visible,
        joining: joining,
        requested: requested,
        approval: true,
      );
      update(visible: false);
      update();
      update(joining: true);
      update(joining: true);
      update(requested: true);
      update(visible: false);
      expect(changes, 4);
    },
  );
}
