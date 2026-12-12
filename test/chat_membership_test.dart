import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/chat_membership.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test('joined supergroup reads the active account status', () async {
    final requests = <String>[];
    final result = await verifyCurrentUserChatMembership(
      chatId: -100123,
      query: (request) async {
        final type = request['@type'] as String;
        requests.add(type);
        return switch (type) {
          'getChat' => {
            '@type': 'chat',
            'id': -100123,
            'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 123},
          },
          'getSupergroup' => {
            '@type': 'supergroup',
            'id': 123,
            'status': {'@type': 'chatMemberStatusMember'},
          },
          _ => throw StateError(type),
        };
      },
    );

    expect(result, CurrentUserChatMembership.joined);
    expect(requests, ['getChat', 'getSupergroup']);
  });

  test('unknown public channel resolves before reporting not joined', () async {
    final requests = <String>[];
    final result = await verifyCurrentUserChatMembership(
      chatId: -100456,
      username: '@navo_public',
      query: (request) async {
        final type = request['@type'] as String;
        requests.add(type);
        return switch (type) {
          'getChat' => throw TdError({
            '@type': 'error',
            'code': 400,
            'message': 'Chat not found',
          }),
          'searchPublicChat' => {
            '@type': 'chat',
            'id': -100456,
            'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 456},
          },
          'getSupergroup' => {
            '@type': 'supergroup',
            'id': 456,
            'is_channel': true,
            'status': {'@type': 'chatMemberStatusLeft'},
          },
          _ => throw StateError(type),
        };
      },
    );

    expect(result, CurrentUserChatMembership.notJoined);
    expect(requests, ['getChat', 'searchPublicChat', 'getSupergroup']);
  });

  test('unknown private chat is safely treated as not joined', () async {
    var requestCount = 0;
    final result = await verifyCurrentUserChatMembership(
      chatId: -100789,
      query: (request) async {
        requestCount++;
        throw TdError({
          '@type': 'error',
          'code': 400,
          'message': 'Chat not found',
        });
      },
    );

    expect(result, CurrentUserChatMembership.notJoined);
    expect(requestCount, 1);
  });

  test('restricted non-member is not allowed to claim', () async {
    final result = await verifyCurrentUserChatMembership(
      chatId: -100321,
      query: (request) async => switch (request['@type']) {
        'getChat' => {
          '@type': 'chat',
          'id': -100321,
          'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 321},
        },
        'getSupergroup' => {
          '@type': 'supergroup',
          'id': 321,
          'status': {'@type': 'chatMemberStatusRestricted', 'is_member': false},
        },
        _ => throw StateError('${request['@type']}'),
      },
    );

    expect(result, CurrentUserChatMembership.notJoined);
  });

  test('rate limits remain service errors instead of membership failures', () {
    expect(
      () => verifyCurrentUserChatMembership(
        chatId: -100999,
        username: 'navo_public',
        query: (_) async => throw TdError({
          '@type': 'error',
          'code': 429,
          'message': 'Too Many Requests',
        }),
      ),
      throwsA(isA<TdError>()),
    );
  });
}
