import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/unread_chat_cycle.dart';

void main() {
  test('locates each unread then returns top and starts a new cycle', () {
    final cycle = UnreadChatCycle();
    const ids = [10, 20, 30];
    for (final id in ids) {
      expect(cycle.candidate(ids), id);
      cycle.didLocate(id);
    }
    expect(cycle.candidate(ids), isNull);
    cycle.reset();
    expect(cycle.candidate(ids), 10);
  });

  test('read removal and row reordering do not repeat visited chats', () {
    final cycle = UnreadChatCycle()..didLocate(10);
    expect(cycle.candidate([20, 30]), 20);
    cycle.didLocate(20);
    expect(cycle.candidate([20, 10, 40, 30]), 40);
  });

  test('pending page loads do not consume a target', () {
    final cycle = UnreadChatCycle()..didLocate(10);
    expect(cycle.candidate([10]), isNull);
    expect(cycle.candidate([10, 20]), 20);
    expect(cycle.candidate([10, 20]), 20);
  });

  test('empty list returns top; independent lists have independent cycles', () {
    final a = UnreadChatCycle()..didLocate(10);
    final b = UnreadChatCycle();
    expect(a.candidate([]), isNull);
    expect(b.candidate([10]), 10);
    expect(a.candidate([10]), isNull);
  });
}
