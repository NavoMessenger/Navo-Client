import '../chat/chat_send_permissions.dart';
import '../tdlib/json_helpers.dart';

/// A story is always sent by reference. Telegram rechecks its audience and
/// expiry. Never upload a copy of the viewer's local media.
class StoryActions {
  const StoryActions(this.poster, this.storyId, this._request, this._current);

  final int poster, storyId;
  final Future<TdObject> Function(TdObject) _request;
  final bool Function() _current;

  Future<TdObject> _read(TdObject request) async {
    if (!_current()) throw StateError('Story no longer active');
    final result = await _request(request);
    if (!_current() || result.type == 'error') {
      throw StateError('Story unavailable');
    }
    return result;
  }

  Future<bool> _allowed(TdObject chat, bool replying) async {
    final type = chat.obj('type');
    if (type?.type == 'chatTypePrivate') {
      return canSendFreePrivateMessage(chat, _read);
    }
    if (replying || chat.boolean('view_as_topics') == true) return false;
    final superId = type?.int64('supergroup_id');
    final basicId = type?.int64('basic_group_id');
    if (type?.type == 'chatTypeSupergroup' && superId != null && superId > 0) {
      final group = await _read({
        '@type': 'getSupergroup',
        'supergroup_id': superId,
      });
      if (group.type != 'supergroup' ||
          group.int64('id') != superId ||
          group['is_direct_messages_group'] == true ||
          group['is_forum'] == true) {
        return false;
      }
      final status = group.obj('status');
      if (status?.type == 'chatMemberStatusCreator') {
        return status?.boolean('is_member') == true;
      }
      if (group.boolean('is_channel') == true ||
          type?.boolean('is_channel') == true) {
        return status?.type == 'chatMemberStatusAdministrator' &&
            status?.obj('rights')?.boolean('can_post_messages') == true;
      }
      if (status?.type == 'chatMemberStatusAdministrator') return true;
      if (group['is_broadcast_group'] == true) return false;
      final full = await _read({
        '@type': 'getSupergroupFullInfo',
        'supergroup_id': superId,
      });
      if (full.type != 'supergroupFullInfo' ||
          full.int64('outgoing_paid_message_star_count') != 0) {
        return false;
      }
      if (GroupBoostAccess.eligible(group) &&
          GroupBoostAccess.fromFull(full).unlocked) {
        return true;
      }
      if (((full['slow_mode_delay_expires_in'] as num?) ?? 0) > 0) return false;
      return _allowsStory(status, chat);
    }
    if (type?.type != 'chatTypeBasicGroup' || basicId == null || basicId <= 0) {
      return false;
    }
    final group = await _read({
      '@type': 'getBasicGroup',
      'basic_group_id': basicId,
    });
    if (group.type != 'basicGroup' || group.int64('id') != basicId) {
      return false;
    }
    final status = group.obj('status');
    if (status?.type == 'chatMemberStatusCreator') {
      return status?.boolean('is_member') == true;
    }
    return status?.type == 'chatMemberStatusAdministrator' ||
        _allowsStory(status, chat);
  }

  bool _allowsStory(TdObject? status, TdObject chat) {
    final permissions = switch (status?.type) {
      'chatMemberStatusMember' => chat.obj('permissions'),
      'chatMemberStatusRestricted' when status?['is_member'] == true =>
        status?.obj('permissions'),
      _ => null,
    };
    return ChatSendPermissions.fromTd(
      permissions,
      fallback: const ChatSendPermissions.none(),
    ).allowsContentType('messageStory');
  }

  /// Only called after the user explicitly confirms the destination or taps
  /// Send. A missing field or a changed source cancels the action.
  Future<bool> send(int destination, {String? reply}) async {
    final replying = reply != null;
    if (poster == 0 ||
        storyId <= 0 ||
        destination == 0 ||
        (replying && (destination != poster || reply.trim().isEmpty))) {
      return false;
    }
    final chat = await _read({'@type': 'getChat', 'chat_id': destination});
    if (chat.type != 'chat' ||
        chat.int64('id') != destination ||
        !await _allowed(chat, replying) ||
        !_current()) {
      return false;
    }
    final story = await _read({
      '@type': 'getStory',
      'story_poster_chat_id': poster,
      'story_id': storyId,
      'only_local': false,
    });
    if (story.type != 'story' ||
        story.int64('poster_chat_id') != poster ||
        story.integer('id') != storyId ||
        story['is_being_posted'] == true ||
        story[replying ? 'can_be_replied' : 'can_be_forwarded'] != true ||
        !_current()) {
      return false;
    }
    final result = await _read({
      '@type': 'sendMessage',
      'chat_id': destination,
      if (replying)
        'reply_to': {
          '@type': 'inputMessageReplyToStory',
          'story_poster_chat_id': poster,
          'story_id': storyId,
        },
      'input_message_content': replying
          ? {
              '@type': 'inputMessageText',
              'text': {'@type': 'formattedText', 'text': reply, 'entities': []},
              'clear_draft': false,
            }
          : {
              '@type': 'inputMessageStory',
              'story_poster_chat_id': poster,
              'story_id': storyId,
            },
    });
    return result.type == 'message' &&
        result.int64('chat_id') == destination &&
        result.obj('sending_state')?.type != 'messageSendingStateFailed';
  }
}
