// Channel direct-message routing uses the shared account-scoped entity store.
// Avoid a second permanent boolean cache: it misses membership updates and
// turns transient request failures into permanent false results.
import '../auth/local_account_scope.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/telegram_entity_store.dart';

Future<bool> isAdministeredDirectMessagesGroup(
  int chatId, {
  Future<Map<String, dynamic>> Function(int)? getChat,
  Future<Map<String, dynamic>> Function(int)? getSupergroup,
  int Function()? scopeRevision,
}) async {
  final revision = scopeRevision ?? () => LocalAccountScope.shared.revision;
  final owner = revision();
  final chatQuery = getChat ?? TelegramEntityStore.shared.getChat;
  final groupQuery = getSupergroup ?? TelegramEntityStore.shared.getSupergroup;
  try {
    final chat = await chatQuery(chatId).timeout(const Duration(seconds: 5));
    if (revision() != owner) return false;
    final type = chat.obj('type');
    if (type?.type != 'chatTypeSupergroup') return false;
    final supergroupId = type?.int64('supergroup_id');
    if (supergroupId == null) return false;
    final group = await groupQuery(
      supergroupId,
    ).timeout(const Duration(seconds: 5));
    if (revision() != owner ||
        group.boolean('is_direct_messages_group') != true) {
      return false;
    }
    final status = group.obj('status')?.type;
    return status == 'chatMemberStatusCreator' ||
        status == 'chatMemberStatusAdministrator';
  } catch (_) {
    return false;
  }
}
