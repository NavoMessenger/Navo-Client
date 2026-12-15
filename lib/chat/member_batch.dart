import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

typedef MemberQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>);

bool canManageMembers(Map<String, dynamic>? status) =>
    status?.type == 'chatMemberStatusCreator' ||
    (status?.type == 'chatMemberStatusAdministrator' &&
        status?.obj('rights')?.boolean('can_restrict_members') == true);

bool ordinaryMember(Map<String, dynamic>? status) =>
    status?.type == 'chatMemberStatusMember' ||
    (status?.type == 'chatMemberStatusRestricted' &&
        status?.boolean('is_member') == true);

class MemberBatch {
  MemberBatch(this.chatId, this.query, this.current);
  final int chatId;
  final MemberQuery query;
  final bool Function() current;

  Map<String, dynamic> _target(int id) => {
    'chat_id': chatId,
    'member_id': {'@type': 'messageSenderUser', 'user_id': id},
  };

  Future<Map<String, dynamic>?> _status(int id) async {
    if (!current()) return null;
    final member = await query({'@type': 'getChatMember', ..._target(id)});
    if (member.obj('member_id')?.int64('user_id') != id) return null;
    return member.obj('status');
  }

  Future<int?> manager() async {
    if (!current()) return null;
    final id = (await query({'@type': 'getMe'})).int64('id');
    if (id == null || id <= 0 || !canManageMembers(await _status(id))) {
      return null;
    }
    return current() ? id : null;
  }

  Future<void> run({
    required int actor,
    required Iterable<int> ids,
    required bool ban,
    required void Function(int, bool) completed,
  }) async {
    if (await manager() != actor) throw StateError('member permission changed');
    for (final id in ids.toSet()) {
      if (!current()) break;
      var ok = false;
      var stop = false;
      try {
        if (id > 0 &&
            id != actor &&
            ordinaryMember(await _status(id)) &&
            current()) {
          final result = await query({
            '@type': ban ? 'banChatMember' : 'setChatMemberStatus',
            ..._target(id),
            if (ban) ...{
              'banned_until_date': 0,
              'revoke_messages': false,
            } else
              'status': {'@type': 'chatMemberStatusLeft'},
          });
          ok = result.type == 'ok';
        }
      } on TdError catch (e) {
        stop =
            e.code == 429 ||
            e.code == 403 ||
            e.message.contains('CHAT_ADMIN_REQUIRED');
      } catch (_) {
        stop = true;
      }
      completed(id, ok);
      if (stop) break;
    }
  }
}
