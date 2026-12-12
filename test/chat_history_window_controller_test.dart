import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_history_window_controller.dart';

void main() {
  test('keeps the visible region and a bounded older-side buffer', () {
    const window = ChatHistoryWindowController(maxMessages: 400, buffer: 120);
    final end = window.olderRetainEnd(
      length: 800,
      visibleMaxIndex: 70,
      protectedIndexes: const <int>{},
    );
    expect(end, 191);
  });

  test('keeps the visible region and a bounded newer-side buffer', () {
    const window = ChatHistoryWindowController(maxMessages: 400, buffer: 120);
    final start = window.newerRetainStart(
      length: 800,
      visibleMinIndex: 730,
      protectedIndexes: const <int>{},
    );
    expect(start, 610);
  });

  test('protected rows extend the retained range', () {
    const window = ChatHistoryWindowController(maxMessages: 4, buffer: 1);
    expect(
      window.olderRetainEnd(
        length: 10,
        visibleMaxIndex: 1,
        protectedIndexes: const <int>{8},
      ),
      9,
    );
    expect(
      window.newerRetainStart(
        length: 10,
        visibleMinIndex: 8,
        protectedIndexes: const <int>{1},
      ),
      1,
    );
  });
}
