import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_viewport_session_store.dart';

void main() {
  test('viewport anchors are isolated by chat and topic', () {
    final store = ChatViewportSessionStore.shared;
    store.clear(1, 0);
    store.clear(1, 7);
    store.clear(2, 0);

    store.put(1, 0, 10);
    store.put(1, 7, 20);
    store.put(2, 0, 30);

    expect(store.get(1, 0), 10);
    expect(store.get(1, 7), 20);
    expect(store.get(2, 0), 30);
  });

  test('invalid anchors are ignored', () {
    final store = ChatViewportSessionStore.shared;
    store.clear(9, 0);
    store.put(9, 0, 0);
    expect(store.get(9, 0), isNull);
  });
}
