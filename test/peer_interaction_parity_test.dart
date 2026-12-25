import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_info_view.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/message_action_menu.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/profile/peer_profile/profile_actions_bar.dart';
import 'package:navo/profile/peer_profile/profile_tab_presence.dart';
import 'package:navo/tdlib/chat_search_cursor.dart';
import 'package:navo/tdlib/peer_details.dart';
import 'package:navo/tdlib/td_read_cache.dart';

void main() {
  test(
    'membership changes apply immediately even with stale media results',
    () {
      for (final mode in [PeerProfileMode.group, PeerProfileMode.channel]) {
        final cached = {PeerProfileTabKind.media, PeerProfileTabKind.members};
        Iterable<PeerProfileTabKind> visible(bool allowed, int count) =>
            liveChatProfileTabs(
              mode: mode,
              content: cached,
              canViewMembers: allowed,
              memberCount: count,
            ).map((t) => t.kind);
        expect(visible(false, 12), [PeerProfileTabKind.media]);
        expect(visible(true, 0), [PeerProfileTabKind.media]);
        expect(visible(true, 12), [
          PeerProfileTabKind.members,
          PeerProfileTabKind.media,
        ]);
        expect(visible(false, 12), [PeerProfileTabKind.media]);
      }
    },
  );

  test(
    'private call rights update the composer, including privacy-only changes',
    () {
      final vm = ChatViewModel(chatId: 21, title: 'Peer', markReadOnOpen: false)
        ..meId = 1
        ..peerUserId = 21;
      addTearDown(vm.dispose);
      void update({bool video = false, bool privacy = false, int user = 21}) =>
          vm.applyConversationUpdateForTesting({
            '@type': 'updateUserFullInfo',
            'user_id': user,
            'user_full_info': {
              'can_be_called': true,
              'supports_video_calls': video,
              'has_private_calls': privacy,
            },
          });
      expect(vm.canOfferPrivateCall, isFalse);
      update();
      expect(vm.canOfferPrivateCall, isTrue);
      expect(vm.canOfferPrivateVideoCall, isFalse);
      final before = vm.composerListenable.value;
      update(video: true);
      expect(vm.canOfferPrivateVideoCall, isTrue);
      expect(vm.composerListenable.value, greaterThan(before));
      update(privacy: true, user: 33);
      expect(vm.canOfferPrivateVideoCall, isTrue);
      update(privacy: true, video: true);
      expect(vm.canOfferPrivateCall, isFalse);
      expect(vm.canOfferPrivateVideoCall, isFalse);
      update(video: true);
      vm.peerIsBot = true;
      expect(vm.canOfferPrivateCall, isFalse);
      vm.peerIsBot = false;
      vm.isGroup = true;
      expect(vm.canOfferPrivateCall, isFalse);
      vm.isGroup = false;
      vm.meId = 21;
      expect(vm.canOfferPrivateCall, isFalse);
    },
  );

  test(
    'secret text searches keep opaque pagination and cannot expand to all chats',
    () {
      Map<String, dynamic> request(int id, String q) => chatSearchRequest(
        chatId: id,
        secret: true,
        query: q,
        filter: 'searchMessagesFilterDocument',
        secretOffset: 'next-page',
        fromMessageId: 100,
      );
      expect(() => request(0, 'text'), throwsArgumentError);
      final text = request(-100, 'text');
      expect(text['@type'], 'searchSecretMessages');
      expect(text['chat_id'], -100);
      expect(text['offset'], 'next-page');
      expect(text.containsKey('from_message_id'), isFalse);
      final files = request(-100, '  ');
      expect(files['@type'], 'searchChatMessages');
      expect(files['from_message_id'], 100);
      expect(files['query'], '');
    },
  );
  test('forum, comment and direct message searches retain the exact topic', () {
    for (final topic in [
      {'@type': 'messageTopicForum', 'forum_topic_id': 1},
      {'@type': 'messageTopicThread', 'message_thread_id': 2},
      {
        '@type': 'messageTopicDirectMessages',
        'direct_messages_chat_topic_id': 3,
      },
    ]) {
      final request = chatSearchRequest(
        chatId: -10,
        secret: false,
        query: 'test',
        filter: 'searchMessagesFilterEmpty',
        topic: topic,
        fromMessageId: 321,
      );
      expect(request['topic_id'], topic);
      expect(request['from_message_id'], 321);
      expect(request['filter'], isNull);
    }
  });
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      'personal, group, channel, saved and secret controls on $platform',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          for (final mode in [
            PeerProfileMode.user,
            PeerProfileMode.group,
            PeerProfileMode.channel,
            PeerProfileMode.secret,
            PeerProfileMode.saved,
          ]) {
            final layout = profileActionLayoutFor(
              mode: mode,
              isMember: true,
              isMuted: false,
              canCall: true,
              canVideoCall: true,
              canPromote: true,
              canDm: true,
            );
            final kinds = [
              ...layout.primary,
              ...layout.overflow,
            ].map((e) => e.kind).toList();
            expect(kinds.toSet(), hasLength(kinds.length));
            expect(layout.primary.length, lessThanOrEqualTo(4));
            expect(
              layout.primary.map((a) => a.kind),
              contains(ProfileActionKind.search),
            );
            if (mode == PeerProfileMode.channel) {
              expect(
                kinds,
                containsAll([
                  ProfileActionKind.dmMessage,
                  ProfileActionKind.promote,
                ]),
              );
            }
            final taps = <ProfileActionKind>[];
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: SizedBox(
                    width:
                        platform == TargetPlatform.android ||
                            platform == TargetPlatform.iOS
                        ? 320
                        : 720,
                    child: ProfileActionsBar(
                      actions: layout.primary,
                      circular: true,
                      onAction: taps.add,
                    ),
                  ),
                ),
              ),
            );
            for (var i = 0; i < layout.primary.length; i++) {
              await tester.tap(find.byType(AppIcon).at(i));
              await tester.pump();
            }
            expect(taps, layout.primary.map((e) => e.kind));
            await tester.pumpWidget(const SizedBox());
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
  test(
    'blocked users can be unblocked without advertising calls or secret chats',
    () {
      final layout = profileActionLayoutFor(
        mode: PeerProfileMode.user,
        isMember: true,
        isMuted: false,
        canCall: true,
        canVideoCall: true,
        isBlocked: true,
      );
      final actions = [
        ...layout.primary,
        ...layout.overflow,
      ].map((e) => e.kind);
      expect(actions, contains(ProfileActionKind.unblock));
      for (final denied in [
        ProfileActionKind.call,
        ProfileActionKind.video,
        ProfileActionKind.secretChat,
        ProfileActionKind.block,
      ]) {
        expect(actions, isNot(contains(denied)));
      }
    },
  );
  test(
    'restricted rights override permissive group defaults and left creators cannot leave twice',
    () {
      final restricted = PeerDetailsParser.membership(
        {
          '@type': 'chatMemberStatusRestricted',
          'is_member': true,
          'permissions': {'can_invite_users': false, 'can_change_info': false},
        },
        defaultCanInvite: true,
        defaultCanChangeInfo: true,
      );
      expect(restricted.capabilities.canInviteUsers, isFalse);
      expect(restricted.capabilities.canChangeInfo, isFalse);
      expect(
        PeerDetailsParser.membership({
          '@type': 'chatMemberStatusCreator',
          'is_member': false,
        }).isMember,
        isFalse,
      );
    },
  );
  test('group membership updates revoke profile actions immediately', () {
    final profile = ChatInfoViewModel(chatId: -1001, title: 'Peer')
      ..isGroup = true
      ..supergroupId = 1;
    addTearDown(profile.dispose);
    void status(String type) => profile.applyEntityUpdateForTesting({
      '@type': 'updateSupergroup',
      'supergroup': {
        'id': 1,
        'status': {'@type': type},
      },
    });
    status('chatMemberStatusMember');
    expect(profile.canLeave, isTrue);
    status('chatMemberStatusLeft');
    expect(profile.canJoin, isTrue);
    status('chatMemberStatusBanned');
    expect(profile.canJoin, isFalse);
    expect(profile.canLeave, isFalse);
  });
  test('channel direct messages never offer group join or leave', () {
    final profile = ChatInfoViewModel(chatId: -1001, title: 'Channel inbox')
      ..isGroup = true
      ..supergroupId = 1;
    addTearDown(profile.dispose);
    for (final type in ['chatMemberStatusLeft', 'chatMemberStatusMember']) {
      profile.applyEntityUpdateForTesting({
        '@type': 'updateSupergroup',
        'supergroup': {
          'id': 1,
          'is_direct_messages_group': true,
          'status': {'@type': type},
        },
      });
      expect(profile.canJoin, isFalse);
      expect(profile.canLeave, isFalse);
    }
  });
  test('local leave immediately clears admin permissions', () {
    final model = ChatViewModel(
      chatId: -1001,
      title: 'Group',
      markReadOnOpen: false,
    );
    addTearDown(model.dispose);
    model.applyChatHeaderForTesting({
      'id': -1001,
      'type': {
        '@type': 'chatTypeSupergroup',
        'supergroup_id': 1,
        'is_channel': false,
      },
    });
    model.applyConversationUpdateForTesting({
      '@type': 'updateSupergroup',
      'supergroup': {
        'id': 1,
        'status': {'@type': 'chatMemberStatusCreator', 'is_member': true},
      },
    });
    expect(model.canRestrictMembers, isTrue);
    model.applyConversationUpdateForTesting({
      '@type': 'navoChatLeft',
      'chat_id': -1001,
    });
    expect(model.canRestrictMembers, isFalse);
    expect(model.canManageGroupCall, isFalse);
    expect(model.canLeaveCurrentGroup, isFalse);
    expect(model.canPinMessages, isFalse);
    expect(model.canReplyHere, isFalse);
  });
  test('closed secret chat stays closed after permission updates', () {
    final model = ChatViewModel(
      chatId: 123,
      title: 'Secret',
      markReadOnOpen: false,
    );
    addTearDown(model.dispose);
    model.applyChatHeaderForTesting({
      'id': 123,
      'type': {'@type': 'chatTypeSecret', 'secret_chat_id': 1, 'user_id': 22},
    });
    model.applyConversationUpdateForTesting({
      '@type': 'updateSecretChat',
      'secret_chat': {
        'id': 1,
        'state': {'@type': 'secretChatStateClosed'},
      },
    });
    model.applyConversationUpdateForTesting({
      '@type': 'updateChatPermissions',
      'chat_id': 123,
      'permissions': {'can_send_basic_messages': true},
    });
    expect(model.secretChatState, 'secretChatStateClosed');
    expect(model.canSendBasicMessages, isFalse);
    expect(model.canReplyHere, isFalse);
    expect(model.canForwardFromChat, isFalse);
  });
  test('protected, read-only and saved permissions are independent', () {
    const allowed = MessageActionPermissions(canReport: true);
    final protected = allowed.forChat(
      protected: true,
      secret: false,
      saved: false,
      canReplyHere: false,
    );
    expect([
      protected.canCopy,
      protected.canSave,
      protected.canForward,
      protected.canReply,
    ], everyElement(isFalse));
    final saved = allowed.forChat(
      protected: false,
      secret: false,
      saved: true,
      canReplyHere: true,
    );
    expect(saved.canReport, isFalse);
    expect(saved.canGetLink, isFalse);
    expect(saved.canForward, isTrue);
  });
  test(
    'saved topic updates are ordered, coalesced and isolated by client',
    () async {
      final cache = TdReadCache();
      final index = cache.savedTopics(1);
      void update(int id, int order) => cache.ingest(1, {
        '@type': 'updateSavedMessagesTopic',
        'topic': {
          'id': id,
          'order': '$order',
          'type': {
            '@type': 'savedMessagesTopicTypeSavedFromChat',
            'chat_id': -id,
          },
        },
      });
      update(5, 9);
      update(7, 15);
      expect(index.ordered.map((e) => e.id), [7, 5]);
      expect(cache.savedTopics(2).isEmpty, isTrue);
      update(7, 0);
      expect(index.fromChat(-7), isNull);
      expect(index.contains(7), isFalse);
      final page = Completer<void>();
      var calls = 0;
      Future<void> load() {
        calls++;
        return page.future;
      }

      final requests = [index.loadMore(load), index.loadMore(load)];
      page.complete();
      await Future.wait(requests);
      expect(calls, 1);
      cache.clearClient(1);
      expect(cache.savedTopics(1).isEmpty, isTrue);
    },
  );
}
