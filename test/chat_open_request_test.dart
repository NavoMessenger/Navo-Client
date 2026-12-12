import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/chat_open_request.dart';

void main() {
  group('ChatOpenRequest', () {
    test('normalizes zero thread and target ids', () {
      final request = const ChatOpenRequest(
        chatId: 7,
        title: 'chat',
        threadId: 0,
        targetMessageId: 0,
        source: ChatOpenSource.search,
      ).normalized();

      expect(request.threadId, isNull);
      expect(request.targetMessageId, isNull);
      expect(request.source, ChatOpenSource.normal);
      expect(request.isMessageTarget, isFalse);
    });

    test('keeps target and thread in one canonical request', () {
      final request = const ChatOpenRequest(
        chatId: -1001,
        title: 'topic',
        threadId: 44,
        targetMessageId: 99,
        source: ChatOpenSource.notification,
      ).normalized();

      expect(request.threadId, 44);
      expect(request.targetMessageId, 99);
      expect(request.source, ChatOpenSource.notification);
      expect(request.isMessageTarget, isTrue);
    });

  });
}
