import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/conversation_history_repository.dart';
import 'package:navo/tdlib/td_client.dart';

const _tipId = 40 << 20;
const _boundary = 20 << 20;
const _empty = <String, dynamic>{'@type': 'messages', 'messages': []};
const _latest = <String, dynamic>{
  '@type': 'messages',
  'messages': [
    {
      '@type': 'message',
      'id': _tipId,
      'chat_id': -10,
      'date': 40,
      'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'latest', 'entities': []},
      },
    },
  ],
};

ChatViewModel _model(ConversationHistoryQuery query, {int? topic}) {
  final model = ChatViewModel(
    chatId: -10,
    title: 'Group',
    markReadOnOpen: false,
    messageThreadId: topic,
    conversationQuery: query,
  );
  addTearDown(model.dispose);
  return model;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final missingCursor in [false, true]) {
    test(
      'unusable unread window opens latest (missing cursor=$missingCursor)',
      () async {
        final requests = <(int, int)>[];
        final model = _model((request, _, _) async {
          final cursor = request['from_message_id'] as int;
          requests.add((cursor, request['offset'] as int));
          if (cursor == 0) return _latest;
          if (missingCursor) {
            throw TdError({'code': 400, 'message': 'MESSAGE_NOT_FOUND'});
          }
          return _empty;
        });
        final boundary = missingCursor ? 0 : _boundary;
        model.unreadDividerAfterMessageId = boundary;
        model.unreadDividerCount = 6;

        expect(await model.loadUnreadWindow(boundary), isTrue);
        expect(model.messages.map((m) => m.id), [_tipId]);
        expect(model.initialHistoryError, isFalse);
        expect(model.anchoredHistory, isFalse);
        expect(model.unreadDividerAfterMessageId, isNull);
        expect(requests.first, (boundary > 0 ? boundary : 1, -30));
        expect(requests.last, (0, 0));
      },
    );
  }

  test(
    'successful unread window retains its anchor without latest fallback',
    () async {
      var calls = 0;
      final model = _model((request, _, _) async {
        calls++;
        expect(request['from_message_id'], _boundary);
        return _latest;
      });
      model.unreadDividerAfterMessageId = _boundary;
      expect(await model.loadUnreadWindow(_boundary), isTrue);
      expect(model.unreadDividerAfterMessageId, _boundary);
      expect(calls, 1);
    },
  );

  test(
    'thread fallback stays on the same thread and accepts an empty latest page',
    () async {
      final cursors = <int>[];
      final model = _model((request, _, _) async {
        expect(request['@type'], 'getMessageThreadHistory');
        expect(request['message_id'], 12 << 20);
        cursors.add(request['from_message_id'] as int);
        return _empty;
      }, topic: 12 << 20);
      expect(await model.loadUnreadWindow(_boundary), isTrue);
      expect(cursors, [_boundary, 0]);
      expect(model.initialHistoryError, isFalse);
      expect(model.messages, isEmpty);
    },
  );

  test(
    'latest access failure remains retryable and a new attempt can recover',
    () async {
      var allowLatest = false;
      final model = _model((request, _, _) async {
        if (request['from_message_id'] != 0) return _empty;
        if (!allowLatest)
          throw TdError({'code': 403, 'message': 'CHAT_ACCESS_DENIED'});
        return _latest;
      });
      expect(await model.loadUnreadWindow(_boundary), isFalse);
      expect(model.initialHistoryError, isTrue);
      expect(model.historyFailure, ConversationHistoryStatus.unavailable);
      allowLatest = true;
      expect(await model.loadUnreadWindow(_boundary), isTrue);
      expect(model.initialHistoryError, isFalse);
    },
  );

  test(
    'rate limits must not trigger more history probes or reconnect retries',
    () async {
      var calls = 0;
      final model = _model((request, _, _) async {
        calls++;
        throw TdError({
          'code': 429,
          'message': 'Too Many Requests: retry after 30',
        });
      });
      expect(await model.loadUnreadWindow(_boundary), isFalse);
      expect(model.historyFailure, ConversationHistoryStatus.rejected);
      expect(calls, 1);
    },
  );

  test('an unread access denial does not probe other pages', () async {
    var calls = 0;
    final model = _model((request, _, _) async {
      calls++;
      expect(request['from_message_id'], _boundary);
      throw TdError({'code': 403, 'message': 'CHAT_ACCESS_DENIED'});
    });
    expect(await model.loadUnreadWindow(_boundary), isFalse);
    expect(model.historyFailure, ConversationHistoryStatus.unavailable);
    expect(calls, 1);
  });

  test('late unread response cannot replace a newer window', () async {
    final pending = Completer<Map<String, dynamic>>();
    var latestCalls = 0;
    final model = _model((request, _, _) async {
      if (request['from_message_id'] != 0) return pending.future;
      latestCalls++;
      return _latest;
    });
    final unread = model.loadUnreadWindow(_boundary);
    expect(await model.loadLatestHistory(), isTrue);
    pending.complete(_empty);
    expect(await unread, isFalse);
    expect(latestCalls, 1);
    expect(model.messages.map((m) => m.id), [_tipId]);
  });
}
