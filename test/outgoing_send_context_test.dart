import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/outgoing_send_context.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> _message(
  int id, {
  int? sendingId,
  int? replyToMessageId,
}) => <String, dynamic>{
  '@type': 'message',
  'id': id,
  'chat_id': 1,
  'date': 1,
  'is_outgoing': true,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 7},
  if (sendingId != null)
    'sending_state': {
      '@type': 'messageSendingStatePending',
      'sending_id': sendingId,
    },
  if (replyToMessageId != null)
    'reply_to': {
      '@type': 'messageReplyToMessage',
      'message_id': replyToMessageId,
      'chat_id': 1,
    },
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'sent', 'entities': []},
  },
};

Map<String, dynamic> _send(String contentType) => <String, dynamic>{
  '@type': contentType == 'album' ? 'sendMessageAlbum' : 'sendMessage',
  'input_message_content': {'@type': contentType},
};

void main() {
  test('composer text sends atomically clear the synced TDLib draft', () {
    final content = buildComposerInputMessageText(text: 'sent');

    expect(content['clear_draft'], isTrue);
    expect((content['text'] as Map)['text'], 'sent');
  });

  test('all composer content keeps exactly one immutable reply target', () {
    const contentTypes = <String>[
      'inputMessageText',
      'inputMessageDice',
      'inputMessagePhoto',
      'inputMessageVideo',
      'inputMessageAnimation',
      'inputMessageSticker',
      'inputMessageDocument',
      'album',
      'inputMessageVoiceNote',
      'inputMessageAudio',
      'inputMessageLocation',
      'inputMessagePoll',
      'inputMessageChecklist',
    ];
    for (var index = 0; index < contentTypes.length; index++) {
      final context = OutgoingSendContext(
        clientId: 9,
        chatId: 1,
        topicKind: OutgoingMessageTopicKind.none,
        sendingId: index + 1,
        reply: const OutgoingReplySnapshot(messageId: 42),
      );
      final request = context.attach(_send(contentTypes[index]));
      expect(request['reply_to'], {
        '@type': 'inputMessageReplyToMessage',
        'message_id': 42,
      });
      expect((request['options'] as Map)['sending_id'], index + 1);
    }
  });

  test('topic, scheduled and paid options merge without replacing fields', () {
    const context = OutgoingSendContext(
      clientId: 9,
      chatId: -1001,
      topicKind: OutgoingMessageTopicKind.forum,
      messageThreadId: 77,
      sendingId: 12,
      reply: OutgoingReplySnapshot(messageId: 42),
      paidMessageStarCount: 3,
      scheduleDate: 123456,
    );
    final request = context.attach({
      '@type': 'sendMessage',
      'options': {'disable_notification': true},
    });
    expect(request['reply_to'], {
      '@type': 'inputMessageReplyToMessage',
      'message_id': 42,
    });
    expect(request['topic_id'], {
      '@type': 'messageTopicForum',
      'forum_topic_id': 77,
    });
    expect(request.containsKey('message_thread_id'), isFalse);
    expect(request['options'], {
      'disable_notification': true,
      '@type': 'messageSendOptions',
      'sending_id': 12,
      'paid_message_star_count': 3,
      'scheduling_state': {
        '@type': 'messageSchedulingStateSendAtDate',
        'send_date': 123456,
      },
    });
  });

  test('thread and direct-message topic shapes stay distinct', () {
    const cases = <(OutgoingMessageTopicKind, Map<String, dynamic>)>[
      (
        OutgoingMessageTopicKind.thread,
        {'@type': 'messageTopicThread', 'message_thread_id': 77},
      ),
      (
        OutgoingMessageTopicKind.directMessages,
        {
          '@type': 'messageTopicDirectMessages',
          'direct_messages_chat_topic_id': 77,
        },
      ),
    ];
    for (final (kind, topic) in cases) {
      final request = OutgoingSendContext(
        clientId: 9,
        chatId: -1001,
        topicKind: kind,
        messageThreadId: 77,
        sendingId: 1,
        reply: const OutgoingReplySnapshot(messageId: 42),
      ).attach(_send('inputMessageText'));
      expect(request['topic_id'], topic);
      expect((request['reply_to'] as Map)['message_id'], 42);
    }
  });

  test('composer clears only the captured reply and next send is ordinary', () {
    final vm = ChatViewModel(chatId: 1, title: 'Chat', markReadOnOpen: false);
    addTearDown(vm.dispose);
    vm.setReply(
      ChatMessage(
        id: 42,
        chatId: 1,
        isOutgoing: false,
        text: 'original',
        date: 1,
        senderName: 'Alice',
      ),
    );
    final replied = vm.buildOutgoingForTesting(_send('inputMessageText'));
    final ordinary = vm.buildOutgoingForTesting(_send('inputMessageText'));
    expect((replied['reply_to'] as Map)['message_id'], 42);
    expect(ordinary.containsKey('reply_to'), isFalse);
    expect((replied['options'] as Map)['sending_id'], isNonZero);
    expect(
      (ordinary['options'] as Map)['sending_id'],
      isNot((replied['options'] as Map)['sending_id']),
    );
  });

  test('group reply keeps the draft unchanged and does not auto-mention', () {
    final vm = ChatViewModel(chatId: 1, title: 'Group', markReadOnOpen: false)
      ..isGroup = true;
    addTearDown(vm.dispose);
    vm.setDraft('answer');

    vm.setReply(
      ChatMessage(
        id: 42,
        chatId: 1,
        isOutgoing: false,
        text: 'original',
        date: 1,
        senderId: 7,
        senderName: 'Alice',
      ),
    );

    expect(vm.draft, 'answer');
    final request = vm.buildOutgoingForTesting(_send('inputMessageText'));
    expect((request['reply_to'] as Map)['message_id'], 42);
  });

  test('pending first frame uses snapshot but server result remains truth', () {
    final vm = ChatViewModel(chatId: 1, title: 'Chat', markReadOnOpen: false);
    addTearDown(vm.dispose);
    vm.setReply(
      ChatMessage(
        id: 42,
        chatId: 1,
        isOutgoing: false,
        text: 'original preview',
        date: 1,
        senderName: 'Alice',
      ),
    );
    final request = vm.buildOutgoingForTesting(_send('inputMessageText'));
    final sendingId = (request['options'] as Map)['sending_id'] as int;
    vm.applyConversationUpdateForTesting({
      '@type': 'updateNewMessage',
      'message': _message(-1, sendingId: sendingId),
    });
    expect(vm.messages.single.replyToMessageId, 42);
    expect(vm.messages.single.replyToPreview, 'original preview');

    vm.applyConversationUpdateForTesting({
      '@type': 'updateMessageSendSucceeded',
      'chat_id': 1,
      'old_message_id': -1,
      'message': _message(100),
    });
    expect(vm.messages.single.id, 100);
    expect(vm.messages.single.replyToMessageId, isNull);
    expect(vm.messages.single.replyToPreview, isNull);
  });

  test('matching server reply inherits only the loaded preview', () {
    final vm = ChatViewModel(chatId: 1, title: 'Chat', markReadOnOpen: false);
    addTearDown(vm.dispose);
    vm.setReply(
      ChatMessage(
        id: 42,
        chatId: 1,
        isOutgoing: false,
        text: 'original preview',
        date: 1,
        senderName: 'Alice',
      ),
    );
    final request = vm.buildOutgoingForTesting(_send('inputMessageText'));
    final sendingId = (request['options'] as Map)['sending_id'] as int;
    vm.applyConversationUpdateForTesting({
      '@type': 'updateNewMessage',
      'message': _message(-2, sendingId: sendingId),
    });
    vm.applyConversationUpdateForTesting({
      '@type': 'updateMessageSendSucceeded',
      'chat_id': 1,
      'old_message_id': -2,
      'message': _message(101, replyToMessageId: 42),
    });
    expect(vm.messages.single.replyToMessageId, 42);
    expect(vm.messages.single.replyToPreview, 'original preview');
  });
}
