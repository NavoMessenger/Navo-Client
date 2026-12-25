import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  final store = TelegramEntityStore.shared;
  setUp(() => store.clearSlot(TdClient.shared.activeSlot));
  tearDown(() => store.clearSlot(TdClient.shared.activeSlot));

  Map<String, dynamic> header({bool? channel}) => {
    '@type': 'chat',
    'id': -1001,
    'title': 'Channel',
    'type': {
      '@type': 'chatTypeSupergroup',
      'supergroup_id': 1,
      'is_channel': ?channel,
    },
  };

  test(
    'boost prompt follows basic text permission, not media or slow mode',
    () {
      store.put(TelegramEntityType.supergroup, 1, {
        '@type': 'supergroup',
        'id': 1,
        'is_channel': false,
        'status': {'@type': 'chatMemberStatusMember'},
      });
      final model = ChatViewModel(
        chatId: -1001,
        title: 'Group',
        markReadOnOpen: false,
      );
      addTearDown(model.dispose);
      void permissions(bool text) => model.applyChatHeaderForTesting({
        ...header(channel: false),
        'permissions': {
          'can_send_basic_messages': text,
          'can_send_photos': false,
          'can_add_link_previews': false,
        },
      });
      void boost(int applied) => model.applyConversationUpdateForTesting({
        '@type': 'updateSupergroupFullInfo',
        'supergroup_id': 1,
        'supergroup_full_info': {
          'unrestrict_boost_count': 1,
          'my_boost_count': applied,
          'slow_mode_delay': 30,
        },
      });
      permissions(true);
      boost(0);
      expect(model.canSendBasicMessages, isTrue);
      expect(model.canBoostToSend, isFalse);
      permissions(false);
      expect(model.canBoostToSend, isTrue);
      boost(1);
      expect(model.canSendBasicMessages, isTrue);
      expect(model.canBoostToSend, isFalse);
    },
  );

  test('chat-list channel identity is available before getChat completes', () {
    final model = ChatViewModel(
      chatId: -1001,
      title: 'Channel',
      markReadOnOpen: false,
      initialChat: ChatSummary(
        id: -1001,
        title: 'Channel',
        lastMessage: '',
        lastMessageId: 0,
        date: 0,
        unreadCount: 0,
        order: 0,
        isMuted: false,
        kind: ChatKind.channel,
      ),
    );
    addTearDown(model.dispose);
    expect(model.isChannel, isTrue);
    model.applyChatHeaderForTesting(header());
    expect(model.isChannel, isTrue);
    model.applyChatHeaderForTesting(header(channel: true));
    expect(model.isChannel, isTrue);
  });

  test('header refresh preserves channel membership and send restrictions', () {
    store.put(TelegramEntityType.supergroup, 1, {
      '@type': 'supergroup',
      'id': 1,
      'is_channel': true,
      'status': {'@type': 'chatMemberStatusMember'},
    });
    store.put(TelegramEntityType.chat, -1001, header(channel: true));
    final model = ChatViewModel(
      chatId: -1001,
      title: 'Channel',
      markReadOnOpen: false,
    );
    addTearDown(model.dispose);
    expect(model.isChannel, isTrue);
    expect(model.canSendMessages, isFalse);
    // Even when the entity cache is evicted, a basic header must not reset
    // known rights or render the channel as a group before enrichment.
    store.clearSlot(TdClient.shared.activeSlot);
    model.applyChatHeaderForTesting(header(channel: true));
    expect(model.isChannel, isTrue);
    expect(model.canSendMessages, isFalse);
    expect(model.sendPermissions.any, isFalse);
    expect(model.canPinMessages, isFalse);
  });

  test(
    'channel DM identity and admin state survive the lightweight refresh',
    () {
      store.put(TelegramEntityType.supergroup, 1, {
        '@type': 'supergroup',
        'id': 1,
        'is_channel': false,
        'is_direct_messages_group': true,
        'is_administered_direct_messages_group': true,
        'status': {'@type': 'chatMemberStatusCreator'},
      });
      final model = ChatViewModel(
        chatId: -1001,
        title: 'DMs',
        markReadOnOpen: false,
      );
      addTearDown(model.dispose);
      model.applyChatHeaderForTesting(header(channel: true));
      expect(model.isChannel, isFalse);
      expect(model.requiresDirectMessagesTopicSelection, isTrue);
      store.clearSlot(TdClient.shared.activeSlot);
      model.applyChatHeaderForTesting(header(channel: true));
      expect(model.isChannel, isFalse);
      expect(model.requiresDirectMessagesTopicSelection, isTrue);
      expect(model.canManageJoinRequests, isTrue);
    },
  );
  test(
    'authoritative membership replacement still updates join and admin rights',
    () {
      void status(String type) => store.put(TelegramEntityType.supergroup, 1, {
        '@type': 'supergroup',
        'id': 1,
        'is_channel': true,
        'status': {'@type': type},
      });
      final model = ChatViewModel(
        chatId: -1001,
        title: 'Channel',
        markReadOnOpen: false,
      );
      addTearDown(model.dispose);
      status('chatMemberStatusLeft');
      model.applyChatHeaderForTesting(header(channel: true));
      expect(model.canJoin, isTrue);
      expect(model.isChatOwner, isFalse);
      status('chatMemberStatusCreator');
      model.applyChatHeaderForTesting(header(channel: true));
      expect(model.canJoin, isFalse);
      expect(model.isChatOwner, isTrue);
      expect(model.canSendMessages, isTrue);
      expect(model.canDeleteMessagesBySender, isTrue);
      status('chatMemberStatusAdministrator');
      model.applyChatHeaderForTesting(header(channel: true));
      expect(model.isChatStaff, isTrue);
      expect(model.isChatOwner, isFalse);
      status('chatMemberStatusMember');
      model.applyChatHeaderForTesting(header(channel: true));
      expect(model.isChatOwner, isFalse);
      expect(model.canSendMessages, isFalse);
      expect(model.canDeleteMessagesBySender, isFalse);
      expect(model.canRestrictMembers, isFalse);
    },
  );
}
