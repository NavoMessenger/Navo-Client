import 'dart:io';
import '../chat/chat_send_permissions.dart';
import '../chat/media_send_prepare.dart';
import '../chat/outgoing_send_context.dart';
import '../tdlib/td_client.dart';
import 'broadcast_models.dart';

class BroadcastError implements Exception {
  BroadcastError(this.reason, {this.code = 0});
  final String reason;
  final int code;
  @override
  String toString() => reason;
}

class BroadcastCheck {
  const BroadcastCheck(this.target, {this.reason = '', this.recent = false});
  final BroadcastTarget target;
  final String reason;
  final bool recent;
  bool get valid => reason.isEmpty;
}

abstract class BroadcastGateway {
  Future<Map<String, dynamic>> query(int slot, Map<String, dynamic> request);
  Future<BroadcastCheck> check(
    int slot,
    BroadcastKind kind,
    BroadcastTarget target,
    bool photo,
  );
  Future<Map<String, dynamic>> parse(String source);
  Future<Map<String, dynamic>> content(
    BroadcastTask task,
    BroadcastRecipient recipient,
  );
  Future<Map<String, dynamic>> send(
    BroadcastTask task,
    BroadcastRecipient recipient,
    Map<String, dynamic> content,
  );
}

class TdBroadcastGateway implements BroadcastGateway {
  TdBroadcastGateway({this.execute});
  final Map<String, dynamic>? Function(Map<String, dynamic>)? execute;
  void Function(int slot, int clientId, int userId)? onIdentity;
  @override
  Future<Map<String, dynamic>> query(int slot, Map<String, dynamic> request) =>
      _request(slot, request, refresh: true);

  Future<Map<String, dynamic>> browse(int slot, Map<String, dynamic> request) =>
      _request(slot, request, refresh: false);

  Future<Map<String, dynamic>> _request(
    int slot,
    Map<String, dynamic> request, {
    required bool refresh,
  }) async {
    final client = TdClient.shared.clientId(slot);
    if (client == null || !TdClient.shared.isClientReady(client)) {
      throw BroadcastError('accountUnavailable');
    }
    Map<String, dynamic> result;
    try {
      result = await TdClient.shared.queryTo(request, client, refresh: refresh);
    } on TdError catch (e) {
      if (TdClient.shared.clientId(slot) != client) {
        throw StateError('accountChanged');
      }
      throw BroadcastError(e.message, code: e.code);
    }
    if (TdClient.shared.clientId(slot) != client) {
      throw StateError('accountChanged');
    }
    if (request['@type'] == 'getMe') {
      onIdentity?.call(slot, client, number(result['id']));
    }
    if (result['@type'] == 'error') {
      throw BroadcastError(
        result['message'] as String? ?? 'error',
        code: result['code'] as int? ?? 0,
      );
    }
    return result;
  }

  @override
  Future<Map<String, dynamic>> parse(String source) async {
    // A plain marker also works inside Markdown code spans, where escaping
    // braces would leave visible backslashes in the final message.
    var marker = 'NAVOBROADCASTNAMEPLACEHOLDER';
    while (source.contains(marker)) {
      marker += 'X';
    }
    final r = (execute ?? TdClient.shared.execute)({
      '@type': 'parseTextEntities',
      'text': source.replaceAll('{{name}}', marker),
      'parse_mode': {'@type': 'textParseModeMarkdown', 'version': 2},
    });
    if (r == null || r['@type'] != 'formattedText') {
      throw BroadcastError('formatInvalid');
    }
    for (final entity in r['entities'] as List? ?? []) {
      if ('${object((entity as Map)['type'])['url'] ?? ''}'.contains(marker)) {
        throw BroadcastError('formatInvalid');
      }
    }
    return replaceBroadcastToken(r, marker, '{{name}}');
  }

  static int number(dynamic v) =>
      v is num ? v.toInt() : int.tryParse('$v') ?? 0;
  static Map<String, dynamic> object(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : {};

  @override
  Future<BroadcastCheck> check(
    int slot,
    BroadcastKind kind,
    BroadcastTarget target,
    bool photo,
  ) async {
    try {
      return await _check(slot, kind, target, photo);
    } on BroadcastError catch (e) {
      final accountError =
          e.reason.contains('FLOOD') ||
          e.reason.contains('USER_RESTRICTED') ||
          e.reason.contains('AUTH_KEY') ||
          e.reason.contains('SESSION_REVOKED');
      if (accountError || !{400, 403, 404, 406}.contains(e.code)) {
        rethrow;
      }
      return BroadcastCheck(
        target,
        reason:
            e.reason.contains('PAID_MESSAGE') ||
                e.reason.contains('PAYMENT_REQUIRED')
            ? 'paid'
            : 'cannotSend',
      );
    }
  }

  Future<BroadcastCheck> _check(
    int slot,
    BroadcastKind kind,
    BroadcastTarget target,
    bool photo,
  ) async {
    BroadcastCheck reject(String reason) =>
        BroadcastCheck(target, reason: reason);
    final chat = await query(slot, {
      '@type': 'getChat',
      'chat_id': target.chatId,
    });
    final type = object(chat['type']);
    var name = '';
    Map<String, dynamic> status = {};
    Map<String, dynamic>? supergroup;
    var channel = false;
    var forum = false;
    if (type['@type'] == 'chatTypePrivate' && kind == BroadcastKind.private) {
      final userId = number(type['user_id']);
      final me = await query(slot, {'@type': 'getMe'});
      final user = await query(slot, {'@type': 'getUser', 'user_id': userId});
      if (userId == number(me['id']) ||
          object(user['type'])['@type'] != 'userTypeRegular') {
        return reject('excludedUser');
      }
      name = user['first_name'] as String? ?? '';
      final can = await query(slot, {
        '@type': 'canSendMessageToUser',
        'user_id': userId,
        'only_local': false,
      });
      if (can['@type'] == 'canSendMessageToUserResultUserHasPaidMessages') {
        return reject('paid');
      }
      if (can['@type'] != 'canSendMessageToUserResultOk') {
        return reject('cannotSend');
      }
    } else if (type['@type'] == 'chatTypeBasicGroup' &&
        kind == BroadcastKind.group) {
      status = object(
        (await query(slot, {
          '@type': 'getBasicGroup',
          'basic_group_id': type['basic_group_id'],
        }))['status'],
      );
    } else if (type['@type'] == 'chatTypeSupergroup' &&
        kind != BroadcastKind.private) {
      final group = await query(slot, {
        '@type': 'getSupergroup',
        'supergroup_id': type['supergroup_id'],
      });
      supergroup = group;
      if (group['is_direct_messages_group'] == true ||
          group['is_direct_messages'] == true)
        return reject('wrongKind');
      channel = group['is_channel'] == true;
      forum = group['is_forum'] == true;
      if (channel != (kind == BroadcastKind.channel)) {
        return reject('wrongKind');
      }
      status = object(group['status']);
      if (number(group['paid_message_star_count']) > 0) return reject('paid');
    } else {
      return reject('wrongKind');
    }
    if (kind != BroadcastKind.private) {
      final st = status['@type'];
      if (!{
            'chatMemberStatusMember',
            'chatMemberStatusCreator',
            'chatMemberStatusAdministrator',
            'chatMemberStatusRestricted',
          }.contains(st) ||
          (st == 'chatMemberStatusCreator' && status['is_member'] == false)) {
        return reject('cannotSend');
      }
      if (st == 'chatMemberStatusLeft' ||
          st == 'chatMemberStatusBanned' ||
          (st == 'chatMemberStatusRestricted' && status['is_member'] != true)) {
        return reject('cannotSend');
      }
      final creator =
          st == 'chatMemberStatusCreator' && status['is_member'] != false;
      final admin = st == 'chatMemberStatusAdministrator';
      if (channel &&
          !(creator ||
              (admin &&
                  object(status['rights'])['can_post_messages'] == true))) {
        return reject('cannotSend');
      }
      if (!channel && !creator && !admin) {
        if (supergroup?['is_broadcast_group'] == true)
          return reject('cannotSend');
        final permissions = st == 'chatMemberStatusRestricted'
            ? object(status['permissions'])
            : object(chat['permissions']);
        if (permissions[photo
                    ? 'can_send_photos'
                    : 'can_send_basic_messages'] !=
                true &&
            (supergroup == null ||
                !await GroupBoostAccess.exempts(
                  supergroup,
                  (request) => query(slot, request),
                ))) {
          return reject('cannotSend');
        }
      }
      if (forum) {
        if (target.topicId == 0) return reject('selectTopic');
        final topic = await query(slot, {
          '@type': 'getForumTopic',
          'chat_id': target.chatId,
          'forum_topic_id': target.topicId,
        });
        final info = object(topic['info']);
        if ((info['is_closed'] == true || info['is_hidden'] == true) &&
            !creator &&
            !(admin && object(status['rights'])['can_manage_topics'] == true)) {
          return reject('topicClosed');
        }
      } else if (target.topicId != 0) {
        return reject('selectTopic');
      }
    }
    if (number(chat['outgoing_paid_message_star_count']) > 0) {
      return reject('paid');
    }
    return BroadcastCheck(
      BroadcastTarget(
        chatId: target.chatId,
        title: chat['title'] as String? ?? target.title,
        topicId: target.topicId,
        topicTitle: target.topicTitle,
        name: name,
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> content(
    BroadcastTask task,
    BroadcastRecipient recipient,
  ) async {
    if (task.photo == null) {
      return {'@type': 'inputMessageText', 'text': recipient.text};
    }
    if (!File(task.photo!).existsSync()) throw BroadcastError('photoMissing');
    return buildOutgoingPhotoContent(
      task.photo!,
      caption: recipient.text,
      geometryCache: OutgoingMediaGeometryCache(),
    );
  }

  @override
  Future<Map<String, dynamic>> send(
    BroadcastTask task,
    BroadcastRecipient recipient,
    Map<String, dynamic> content,
  ) {
    final client = TdClient.shared.clientId(task.slot)!;
    final context = OutgoingSendContext(
      clientId: client,
      chatId: recipient.target.chatId,
      topicKind: recipient.target.topicId == 0
          ? OutgoingMessageTopicKind.none
          : OutgoingMessageTopicKind.forum,
      messageThreadId: recipient.target.topicId,
      sendingId: recipient.sendingId!,
    );
    return query(
      task.slot,
      context.attach({
        '@type': 'sendMessage',
        'input_message_content': content,
      }),
    );
  }

  Future<List<Map<String, dynamic>>> chats(
    int slot,
    BroadcastKind kind, {
    int? folderId,
    bool loadMore = false,
  }) async {
    final list = folderId == null
        ? {'@type': 'chatListMain'}
        : folderId == -1
        ? {'@type': 'chatListArchive'}
        : {'@type': 'chatListFolder', 'chat_folder_id': folderId};
    if (loadMore) {
      try {
        await query(slot, {
          '@type': 'loadChats',
          'chat_list': list,
          'limit': 100,
        });
      } on BroadcastError catch (e) {
        if (e.code != 404) rethrow;
      }
    }
    final response = await query(slot, {
      '@type': 'getChats',
      'chat_list': list,
      'limit': 10000,
    });
    final output = <Map<String, dynamic>>[];
    final me = kind == BroadcastKind.private
        ? await query(slot, {'@type': 'getMe'})
        : null;
    for (final id in response['chat_ids'] as List? ?? []) {
      final chat = await query(slot, {'@type': 'getChat', 'chat_id': id});
      final t = object(chat['type']);
      final match = switch (kind) {
        BroadcastKind.private => t['@type'] == 'chatTypePrivate',
        BroadcastKind.group =>
          t['@type'] == 'chatTypeBasicGroup' ||
              (t['@type'] == 'chatTypeSupergroup' && t['is_channel'] != true),
        BroadcastKind.channel =>
          t['@type'] == 'chatTypeSupergroup' && t['is_channel'] == true,
      };
      if (match) {
        if (kind == BroadcastKind.private) {
          if (t['user_id'] == me?['id']) continue;
          final user = await query(slot, {
            '@type': 'getUser',
            'user_id': t['user_id'],
          });
          if (object(user['type'])['@type'] != 'userTypeRegular') continue;
        }
        output.add(chat);
      }
    }
    return output;
  }

  Future<List<Map<String, dynamic>>> topics(int slot, int chatId) async {
    final output = <Map<String, dynamic>>[];
    var date = 0, message = 0, topicId = 0;
    while (true) {
      final result = await query(slot, {
        '@type': 'getForumTopics',
        'chat_id': chatId,
        'query': '',
        'offset_date': date,
        'offset_message_id': message,
        'offset_forum_topic_id': topicId,
        'limit': 100,
      });
      final page = (result['topics'] as List? ?? []).map(object).toList();
      if (page.isEmpty) break;
      for (final t in page) {
        final info = object(t['info']);
        if (info['is_closed'] != true && info['is_hidden'] != true) {
          output.add(info);
        }
      }
      final last = page.last;
      final info = object(last['info']);
      final next = number(info['forum_topic_id'] ?? info['message_thread_id']);
      if (next == topicId) break;
      topicId = next;
      final msg = object(last['last_message']);
      date = number(msg['date']);
      message = number(msg['id']);
    }
    return output;
  }
}
