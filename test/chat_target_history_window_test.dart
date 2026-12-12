import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_target_history_window.dart';
import 'package:navo/tdlib/td_models.dart';

ChatMessage _message(int id, {int albumId = 0}) => ChatMessage(
  id: id,
  isOutgoing: false,
  text: 'message $id',
  date: id,
  mediaAlbumId: albumId,
);

void main() {
  group('target history window', () {
    test('metadata alone never forms a target history page', () {
      expect(buildTargetHistoryWindow(targetId: 50, target: _message(50),
        page: const TargetHistoryPage.failure(), source: TargetHistoryWindowSource.centered), isNull);
    });

    test('accepts a one-row history page without closing either boundary', () {
      final window = buildTargetHistoryWindow(
        targetId: 50,
        target: _message(50),
        page: TargetHistoryPage(
          messages: <ChatMessage>[_message(50)],
          succeeded: true,
          totalCount: 20,
        ),
        source: TargetHistoryWindowSource.centered,
      );

      expect(window, isNotNull);
      expect(window!.hasOlder, isTrue);
      expect(window.hasNewer, isTrue);
    });

    test('approximate count of one is not authoritative boundary evidence', () {
      final window = buildTargetHistoryWindow(
        targetId: 50,
        target: _message(50),
        page: TargetHistoryPage(
          messages: <ChatMessage>[_message(50)],
          succeeded: true,
          totalCount: 1,
        ),
        source: TargetHistoryWindowSource.centered,
      );

      expect(window, isNotNull);
      expect(window!.authoritativeSingle, isFalse);
      expect(window.hasOlder, isTrue);
      expect(window.hasNewer, isTrue);
    });

    test('accepts a target with surrounding context', () {
      final window = buildTargetHistoryWindow(
        targetId: 50,
        target: _message(50),
        page: TargetHistoryPage(
          messages: <ChatMessage>[_message(49), _message(50), _message(51)],
          succeeded: true,
          totalCount: 20,
        ),
        source: TargetHistoryWindowSource.warmRetry,
      );

      expect(window?.messages.map((message) => message.id), <int>[49, 50, 51]);
      expect(window?.source, TargetHistoryWindowSource.warmRetry);
      expect(window?.authoritativeSingle, isFalse);
    });

    test('uses an album sibling when the exact target is not in history', () {
      final window = buildTargetHistoryWindow(
        targetId: 52,
        target: _message(52, albumId: 900),
        page: TargetHistoryPage(
          messages: <ChatMessage>[
            _message(49),
            _message(50, albumId: 900),
            _message(51, albumId: 900),
            _message(53),
          ],
          succeeded: true,
          totalCount: 20,
        ),
        source: TargetHistoryWindowSource.centered,
      );

      expect(window?.targetId, 50);
      expect(window?.messages.map((message) => message.id), <int>[
        49,
        50,
        51,
        53,
      ]);
    });

    test('directional edges can confirm a real single-message chat', () {
      final window = buildTargetHistoryWindow(
        targetId: 50,
        target: _message(50),
        page: TargetHistoryPage(
          messages: <ChatMessage>[_message(50)],
          succeeded: true,
        ),
        source: TargetHistoryWindowSource.directional,
        olderEdgeConfirmed: true,
        newerEdgeConfirmed: true,
        directionalProbeCompleted: true,
      );

      expect(window?.authoritativeSingle, isTrue);
      expect(window?.source, TargetHistoryWindowSource.single);
    });

    test('crops around target without splitting an album', () {
      final messages = <ChatMessage>[
        for (var id = 1; id <= 220; id++)
          _message(id, albumId: id >= 99 && id <= 103 ? 700 : 0),
      ];
      final window = buildTargetHistoryWindow(
        targetId: 101,
        target: _message(101, albumId: 700),
        page: TargetHistoryPage(
          messages: messages,
          succeeded: true,
          totalCount: messages.length,
        ),
        source: TargetHistoryWindowSource.directional,
      );

      expect(window, isNotNull);
      expect(window!.messages.length, lessThanOrEqualTo(100));
      expect(window.messages.any((message) => message.id == 101), isTrue);
      expect(
        window.messages.where((message) => message.mediaAlbumId == 700).length,
        5,
      );
      final newer = window.messages.where((message) => message.id > 103).length;
      expect(newer, lessThanOrEqualTo(30));
    });
  });
}
