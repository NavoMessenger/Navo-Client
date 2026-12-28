import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../../resource/owner_session_store.dart';
import '../../resource/resource_api.dart';
import '../../resource/resource_controller.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/json_helpers.dart';
import '../../auth/local_account_scope.dart';

/// Never send message text, model credentials or Telegram peer IDs to this service.
class ExecutionDevice {
  static String marker(List<Object?> fields) =>
      sha256.convert(utf8.encode(jsonEncode(fields))).toString();

  static Future<Map<String, dynamic>> request(
    String action, {
    int? chat,
    int? topic,
    int? message,
    String? purpose,
    int? version,
  }) async {
    final td = TdClient.shared;
    final client = td.requestClientId;
    final revision = LocalAccountScope.shared.revision;
    bool current() =>
        revision == LocalAccountScope.shared.revision &&
        td.requestClientId == client;
    final me = (await td.queryTo({'@type': 'getMe'}, client)).int64('id');
    if (me == null || !current()) throw StateError('account_changed');
    final token = await OwnerSessionStore.token(me);
    if (!current()) throw StateError('account_changed');
    if (token == null) throw StateError('identity_required');
    if (!await ResourceController.shared.ensureDevice())
      throw StateError('device_required');
    if (!current()) throw StateError('account_changed');
    final response = await ResourceApi.callFunction(
      'telegram-ai',
      {
        'owner': me,
        'action': action,
        if (chat != null) 'scope': marker([me, chat, topic ?? 0]),
        if (message != null) 'event': marker([me, chat, message]),
        if (purpose != null) 'purpose': purpose,
        if (version != null) 'version': version,
      },
      accessToken: token,
      timeout: const Duration(seconds: 18),
    );
    if (!current()) throw StateError('account_changed');
    if (response is! Map || response['ok'] != true)
      throw StateError('unverified_action');
    return Map<String, dynamic>.from(response);
  }
}
