import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test('username chat cache is isolated by TDLib client', () {
    final client = TdClient.shared;
    client.cacheChatIdForUsername('SameName', 101, clientId: 7001);
    client.cacheChatIdForUsername('samename', 202, clientId: 7002);

    expect(client.cachedChatIdForUsername('SAMENAME', clientId: 7001), 101);
    expect(client.cachedChatIdForUsername('SameName', clientId: 7002), 202);

    client.evictCachedChatIdForUsername('samename', clientId: 7001);
    client.evictCachedChatIdForUsername('samename', clientId: 7002);
  });
}
