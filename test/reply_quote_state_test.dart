import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/reply_quote_resolver.dart';
import 'package:navo/chat/reply_hydration_priority.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';

ChatMessage message({int? replyToMessageId}) => ChatMessage(
  id: 1,
  isOutgoing: false,
  text: 'body',
  date: 1,
  replyToMessageId: replyToMessageId,
);

void main() {
  test('reply starts resolving without animated state', () {
    final value = message(replyToMessageId: 2);
    expect(value.replyQuoteState, ReplyQuoteState.resolving);
    expect(value.hasReplyQuotePending, isTrue);
  });

  test('missing reply keeps stable unavailable quote chrome', () {
    final value = message(replyToMessageId: 2)
      ..replyToPreview = 'quoted'
      ..replyToSender = 'sender'
      ..replyToEntities = const [
        MessageTextEntity(offset: 0, length: 1, type: 'textEntityTypeBold'),
      ]
      ..replyToSenderUserId = 42;

    markReplyQuoteUnavailable(value);

    expect(value.replyQuoteState, ReplyQuoteState.missing);
    expect(value.hasReplyQuoteContent, isTrue);
    expect(value.hasReplyQuotePending, isFalse);
    expect(value.replyToPreview, isNotEmpty);
    expect(value.replyToSender, isNull);
    expect(value.replyToEntities, isEmpty);
    expect(value.replyToSenderUserId, isNull);
  });

  test('exhausted transient retries preserve a displayable partial quote', () {
    final value = message(replyToMessageId: 2)..replyToPreview = 'caption';

    finishReplyQuoteAfterTransientFailure(value);

    expect(value.replyQuoteState, ReplyQuoteState.failed);
    expect(value.replyToPreview, 'caption');
    expect(value.hasReplyQuotePending, isFalse);
  });

  test('classifies missing and access errors as terminal', () {
    expect(
      isReplyQuoteTerminalError(
        TdError({'code': 404, 'message': 'Message not found'}),
      ),
      isTrue,
    );
    expect(
      isReplyQuoteTerminalError(
        TdError({'code': 500, 'message': 'Request timeout'}),
      ),
      isFalse,
    );
  });

  test('TDLib unknown reply chat id falls back to the owning chat', () {
    final value = TDParse.message({
      '@type': 'message',
      'id': 10,
      'chat_id': 99,
      'date': 1,
      'is_outgoing': false,
      'reply_to': {
        '@type': 'messageReplyToMessage',
        'chat_id': 0,
        'message_id': 9,
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'quoted'},
        },
      },
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'body'},
      },
    });

    expect(value, isNotNull);
    expect(value!.replyToChatId, isNull);
    expect(value.replyToPreview, 'quoted');
    expect(value.replyQuoteState, ReplyQuoteState.resolved);
  });

  test('same-chat quote text displays while original media hydrates', () {
    final value = TDParse.message({
      '@type': 'message',
      'id': 10,
      'chat_id': 99,
      'date': 1,
      'is_outgoing': false,
      'reply_to': {
        '@type': 'messageReplyToMessage',
        'chat_id': 99,
        'message_id': 9,
        'quote': {
          '@type': 'textQuote',
          'text': {'@type': 'formattedText', 'text': 'photo caption'},
          'is_manual': false,
        },
      },
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'body'},
      },
    });

    expect(value, isNotNull);
    expect(value!.replyToPreview, 'photo caption');
    expect(value.replyQuoteState, ReplyQuoteState.resolving);
    expect(replyQuoteNeedsHydration(value), isTrue);
    expect(value.hasReplyQuoteContent, isTrue);
    expect(value.hasReplyQuotePending, isFalse);
  });

  test('reply preview selects the small file and preserves minithumbnail', () {
    final mini = Uint8List.fromList(<int>[1, 2, 3]);
    final source = TdFileRef(
      id: 900,
      miniThumb: mini,
      thumbnail: TdFileRef(id: 90),
    );

    final preview = TDParse.replyPreviewFileRef(source);

    expect(preview?.id, 90);
    expect(preview?.thumbnail, isNull);
    expect(preview?.miniThumb, same(mini));
  });

  test('same-target merge keeps a terminal reply state and metadata', () {
    ReplyQuoteDiagnostics.stateRegressionBlocked = 0;
    final previous = message(replyToMessageId: 2)
      ..replyToPreview = 'photo'
      ..replyToSender = 'Alice'
      ..replyToImage = TdFileRef(id: 20)
      ..replyQuoteState = ReplyQuoteState.resolved;
    final update = message(replyToMessageId: 2);

    update.mergeReplyQuoteSnapshotFrom(previous);

    expect(update.replyQuoteState, ReplyQuoteState.resolved);
    expect(update.replyToPreview, 'photo');
    expect(update.replyToSender, 'Alice');
    expect(update.replyToImage?.id, 20);
    expect(ReplyQuoteDiagnostics.stateRegressionBlocked, 1);
  });

  test('changed reply target never inherits the previous snapshot', () {
    final previous = message(replyToMessageId: 2)
      ..replyToPreview = 'old'
      ..replyToImage = TdFileRef(id: 20)
      ..replyQuoteState = ReplyQuoteState.resolved;
    final update = message(replyToMessageId: 3);

    update.mergeReplyQuoteSnapshotFrom(previous);

    expect(update.replyQuoteState, ReplyQuoteState.resolving);
    expect(update.replyToPreview, isNull);
    expect(update.replyToImage, isNull);
  });
}
