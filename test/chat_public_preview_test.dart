import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  final store = TelegramEntityStore.shared;
  setUp(() => store.clearSlot(TdClient.shared.activeSlot));
  tearDown(() => store.clearSlot(TdClient.shared.activeSlot));
  const header = <String, dynamic>{
    '@type': 'chat',
    'id': -1001,
    'title': 'Preview',
    'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 1},
  };
  ChatViewModel model(Map<String, dynamic>? group) {
    if (group != null) store.put(TelegramEntityType.supergroup, 1, group);
    final vm = ChatViewModel(
      chatId: -1001,
      title: 'Preview',
      markReadOnOpen: false,
    );
    addTearDown(vm.dispose);
    vm.applyChatHeaderForTesting(header);
    vm.isMember = false;
    vm.canJoin = true;
    return vm;
  }

  for (final channel in [true, false]) {
    test(
      'public ${channel ? 'channel' : 'group'} keeps transcript before joining',
      () {
        final vm = model({
          'is_channel': channel,
          'usernames': {
            'active_usernames': ['public_preview'],
          },
          'status': {'@type': 'chatMemberStatusLeft'},
        });
        expect(vm.isPublicChat, isTrue);
        expect(vm.shouldShowJoinPreview, isFalse);
        vm.initialLoaded = true;
        expect(vm.shouldShowJoinPreview, isFalse);
        expect(vm.canJoin, isTrue);
        expect(vm.canSendAnyMessages, isFalse);
        // Cache eviction/header refresh must preserve known visibility.
        store.clearSlot(TdClient.shared.activeSlot);
        vm.applyChatHeaderForTesting(header);
        expect(vm.isPublicChat, isTrue);
      },
    );
  }
  test('private preview waits for history, and excludes threads', () {
    final vm = model({'usernames': null, 'is_channel': true});
    expect(vm.shouldShowJoinPreview, isFalse);
    vm.initialLoaded = true;
    expect(vm.shouldShowJoinPreview, isTrue);
    vm.isMember = true;
    expect(vm.shouldShowJoinPreview, isFalse);
    vm.isMember = false;
    vm.messageThreadId = 123;
    expect(vm.shouldShowJoinPreview, isFalse);
  });
  test('approval update exits a private preview and clears the pending state', () {
    final vm = model({'usernames': {'active_usernames': <String>[]}})
      ..initialLoaded = true
      ..joinRequested = true;
    expect(vm.shouldShowJoinPreview, isTrue);
    vm.applyConversationUpdateForTesting({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 1,
        'status': {'@type': 'chatMemberStatusMember'},
      },
    });
    expect(vm.isMember, isTrue);
    expect(vm.joinRequested, isFalse);
    expect(vm.shouldShowJoinPreview, isFalse);
  });
  test('unknown visibility does not masquerade as a private invitation', () {
    final vm = model(null)..initialLoaded = true;
    expect(vm.shouldShowJoinPreview, isFalse);
  });
  test('disabled editable username does not make a private group public', () {
    final vm = model({
      'usernames': {
        'active_usernames': <String>[],
        'editable_username': 'disabled',
        'disabled_usernames': ['disabled'],
      },
    })..initialLoaded = true;
    expect(vm.isPublicChat, isFalse);
    expect(vm.shouldShowJoinPreview, isTrue);
  });
  test('location-based public group keeps transcript', () {
    final vm = model({'has_location': true})..initialLoaded = true;
    expect(vm.isPublicChat, isTrue);
    expect(vm.shouldShowJoinPreview, isFalse);
  });
}
