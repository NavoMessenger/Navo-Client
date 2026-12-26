import 'dart:async';

import '../tdlib/json_helpers.dart';

typedef OwnerBindingChallenge = ({String code, String url});
typedef OwnerBindingResult = ({
  String status,
  String? token,
  String? refreshToken,
  int? expiresAt,
  int? tgUserId,
  String? username,
});

/// One account-scoped proof at a time. Timeout and cancellation invalidate
/// late replies before they can persist a credential or send another challenge.
class OwnerAutoVerification {
  Future<bool>? _pending;
  Object? _key;
  int _generation = 0;
  Completer<bool>? _cancelled;

  void cancel() {
    _generation++;
    _pending = null;
    _key = null;
    final cancelled = _cancelled;
    _cancelled = null;
    if (cancelled != null && !cancelled.isCompleted) cancelled.complete(false);
  }

  Future<bool> ensure({
    required Object key,
    required bool Function() isCurrent,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
    required Future<String?> Function(int) readToken,
    required Future<OwnerBindingChallenge?> Function(
      bool fresh,
      bool Function() valid,
    )
    begin,
    required Future<OwnerBindingResult?> Function(String code) poll,
    required Future<bool> Function(OwnerBindingResult, bool Function()) save,
    int? expectedUserId,
    Future<bool> Function(Uri link)? manualStart,
    Duration timeout = const Duration(seconds: 45),
    Future<void> Function()? pause,
  }) {
    if (_pending != null && _key == key) return _pending!;
    cancel();
    final generation = _generation;
    final cancelled = _cancelled = Completer<bool>();
    _key = key;
    bool current() => generation == _generation && isCurrent();
    void check() {
      if (!current()) throw StateError('ownerVerificationCancelled');
    }

    Future<Map<String, dynamic>> request(Map<String, dynamic> body) async {
      check();
      final response = await query(body);
      check();
      if (response.type == 'error') throw StateError('ownerVerificationFailed');
      return response;
    }

    final operation = Future<bool>(() async {
      final me = await request({'@type': 'getMe'});
      final userId = me.int64('id');
      if (userId == null ||
          userId <= 0 ||
          (expectedUserId != null && expectedUserId != userId)) {
        return false;
      }
      String? token;
      try {
        token = await readToken(userId);
      } catch (_) {
        // A failed refresh or corrupt local credential needs a fresh proof.
      }
      check();
      if (token != null && token.isNotEmpty) return true;
      for (var attempt = 0; attempt < 2; attempt++) {
        final challenge = await begin(attempt > 0, current);
        check();
        if (challenge == null) return false;
        final link = Uri.tryParse(challenge.url);
        if (link == null ||
            link.scheme != 'https' ||
            !const {'t.me', 'navo.social'}.contains(link.host) ||
            link.hasFragment ||
            link.userInfo.isNotEmpty ||
            link.hasPort ||
            link.pathSegments.length != 1 ||
            !RegExp(r'^[A-Za-z0-9_]+$').hasMatch(link.pathSegments.single) ||
            link.queryParametersAll.length != 1 ||
            link.queryParametersAll['start']?.length != 1 ||
            link.queryParameters['start'] != 'navo_${challenge.code}' ||
            !RegExp(r'^[A-Za-z0-9]{12,32}$').hasMatch(challenge.code)) {
          return false;
        }
        if (manualStart != null) {
          if (!await manualStart(link)) return false;
          check();
        } else {
          final chat = await request({
            '@type': 'searchPublicChat',
            'username': link.pathSegments.single,
          });
          final botId = chat.obj('type')?.int64('user_id');
          final chatId = chat.int64('id');
          if (chat.obj('type')?.type != 'chatTypePrivate' ||
              botId == null ||
              botId <= 0 ||
              chatId == null) {
            return false;
          }
          final bot = await request({'@type': 'getUser', 'user_id': botId});
          if (bot.obj('type')?.type != 'userTypeBot') return false;
          await request({
            '@type': 'sendBotStartMessage',
            'bot_user_id': botId,
            'chat_id': chatId,
            'parameter': 'navo_${challenge.code}',
          });
        }
        while (true) {
          final result = await poll(challenge.code);
          check();
          if (result?.status == 'confirmed') {
            if (result!.tgUserId != userId ||
                (result.token ?? '').isEmpty ||
                (result.refreshToken ?? '').isEmpty ||
                (result.expiresAt ?? 0) <=
                    DateTime.now().millisecondsSinceEpoch ~/ 1000) {
              return false;
            }
            final activeUser = await request({'@type': 'getMe'});
            if (activeUser.int64('id') != userId) return false;
            final saved = await save(result, current);
            check();
            return saved;
          }
          if (result?.status == 'expired' || result?.status == 'unknown') break;
          if (result != null && result.status != 'pending') return false;
          await (pause?.call() ??
              Future<void>.delayed(const Duration(seconds: 2)));
          check();
        }
      }
      return false;
    });
    final result = Future.any<bool>([operation, cancelled.future])
        .timeout(
          timeout,
          onTimeout: () {
            if (generation == _generation) cancel();
            return false;
          },
        )
        .catchError((Object _) => false);
    return _pending = result.whenComplete(() {
      if (generation == _generation) {
        _pending = null;
        _key = null;
        _cancelled = null;
      }
    });
  }
}
