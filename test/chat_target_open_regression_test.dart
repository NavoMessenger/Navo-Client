import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String modelSource;
  late String viewSource;

  setUpAll(() {
    modelSource = File('lib/chat/chat_view_model.dart').readAsStringSync();
    viewSource = File('lib/chat/chat_view.dart').readAsStringSync();
  });

  test(
    'target acquisition is owned by the repository, not the business model',
    () {
      final repository = File(
        'lib/chat/conversation_history_repository.dart',
      ).readAsStringSync();
      expect(modelSource, contains('_historyRepository.targetWindow('));
      expect(modelSource, isNot(contains('_queryTargetHistoryPage(')));
      expect(
        repository,
        contains('source: TargetHistoryWindowSource.centered'),
      );
      expect(
        repository,
        contains('source: TargetHistoryWindowSource.directional'),
      );
      expect(repository, isNot(contains('warmRetries++')));
    },
  );

  test(
    'active-chat target failure keeps the current transcript and viewport',
    () {
      final locateStart = viewSource.indexOf(
        'Future<bool> _locateMessage(int messageId)',
      );
      final locateEnd = viewSource.indexOf(
        'void _flashJumpHighlight',
        locateStart,
      );
      expect(locateStart, greaterThanOrEqualTo(0));
      expect(locateEnd, greaterThan(locateStart));
      final locate = viewSource.substring(locateStart, locateEnd);
      expect(locate, isNot(contains('_returnToLatest')));
      expect(locate, contains('_session.requestMessage('));
      expect(viewSource, contains('chatJumpToMessageFailed'));
      expect(viewSource, contains('canCommit: current'));
    },
  );

  test(
    'notification viewport never degrades an unavailable message to chat',
    () {
      final start = viewSource.indexOf('locate: (messageId) async {');
      final end = viewSource.indexOf(
        '    );\n    NotificationViewports.register',
        start,
      );
      expect(start, greaterThanOrEqualTo(0));
      expect(end, greaterThan(start));
      final notificationLocate = viewSource.substring(start, end);
      expect(
        notificationLocate,
        contains('NotificationOpenResult.permanentlyUnavailable'),
      );
      expect(notificationLocate, isNot(contains('requestLatest')));
      expect(notificationLocate, isNot(contains('return true')));
    },
  );

  test('visible arrays are cleared only in the atomic commit section', () {
    final aroundMethod = modelSource.substring(
      modelSource.indexOf('Future<bool> _loadAroundMessage('),
      modelSource.indexOf('/// 未读打开专用'),
    );
    final validated = aroundMethod.indexOf('if (validatedWindow == null)');
    final atomicCommit = aroundMethod.indexOf('// Atomic commit:');
    final clear = aroundMethod.indexOf('_allMessages = [];');
    expect(validated, greaterThanOrEqualTo(0));
    expect(atomicCommit, greaterThan(validated));
    expect(clear, greaterThan(atomicCommit));
  });
}
