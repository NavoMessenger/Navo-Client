import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reply hydration is local-first, single-flight and frame-coalesced', () {
    final source = File('lib/chat/chat_view_model.dart').readAsStringSync();
    final loaderStart = source.indexOf(
      'Future<ChatMessage?> _loadQuotedMessage',
    );
    final loaderEnd = source.indexOf(
      'Future<ChatMessage?> _queryQuotedMessage',
      loaderStart,
    );
    final loader = source.substring(loaderStart, loaderEnd);
    expect(loader, contains('_replyMessageCache'));
    expect(loader, contains('_replyMessageLoads[key]'));

    final queryStart = loaderEnd;
    final queryEnd = source.indexOf(
      'void _scheduleReplyRetry',
      queryStart,
    );
    final query = source.substring(queryStart, queryEnd);
    expect(
      query.indexOf("'@type': 'getMessageLocally'"),
      lessThan(query.indexOf("'@type': 'getRepliedMessage'")),
    );
    expect(query, isNot(contains("'@type': 'getChatHistory'")));

    final localApply = source.indexOf(
      '_applyReply(target, _allMessages[idx]);',
    );
    final localNotify = source.indexOf(
      'replyQuoteUpdates.changed(target.id);',
      localApply,
    );
    expect(localNotify, greaterThan(localApply));
    final updates = File('lib/chat/reply_quote_updates.dart').readAsStringSync();
    expect(updates, contains('scheduleFrameCallback'));
    expect(source, isNot(contains('Timer(const Duration(milliseconds: 12)')));
    expect(source, contains('_replyHydrationRetryScheduled.contains(_replyKey(m))'));
    expect(source, contains('_replySenderLoads[senderId]'));
    expect(source, contains('_replyHydrationRefillScheduled'));
    expect(source, contains('m.replyQuoteState == ReplyQuoteState.resolved'));
    expect(
      source,
      contains('!replyQuoteNeedsHydration(owner)'),
    );
  });
}
