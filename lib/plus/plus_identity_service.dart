import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../resource/resource_api.dart';
import '../tdlib/td_client.dart';
import 'plus_auto_verification.dart';

/// A captured Telegram session; every request stays on its original client.
abstract class PlusVerificationAccount {
  int get clientId;
  bool get isCurrent;
  Future<Map<String, dynamic>> query(Map<String, dynamic> request);
}

class PlusExternalBinding {
  const PlusExternalBinding({
    required this.token,
    required this.url,
    required this.proof,
    required this.device,
    required this.telegramId,
    required this.identityGeneration,
    required this.account,
  });

  final String token;
  final String url;
  final String proof;
  final String device;
  final String telegramId;
  final int identityGeneration;
  final PlusVerificationAccount account;
}

class _TdVerificationAccount implements PlusVerificationAccount {
  _TdVerificationAccount() : clientId = TdClient.shared.requestClientId;
  @override
  final int clientId;
  @override
  bool get isCurrent =>
      TdClient.shared.isRequestClientActive &&
      TdClient.shared.requestClientId == clientId;
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> request) => TdClient
      .shared
      .runWithClient(clientId, () => TdClient.shared.query(request));
}

class PlusIdentityService extends ChangeNotifier {
  PlusIdentityService({
    http.Client? client,
    PlusVerificationAccount Function()? verificationAccount,
  }) : _client = client ?? http.Client(),
       _verificationAccount = verificationAccount ?? _TdVerificationAccount.new;

  final PlusVerificationAccount Function() _verificationAccount;

  final http.Client _client;
  final _automatic = PlusAutoVerification();
  void cancelAutomaticVerification() => _automatic.cancel();

  Future<Map<String, dynamic>> currentAccount() =>
      _verificationAccount().query({'@type': 'getMe'});

  Future<void> ensureCurrentAccount({bool Function()? isCurrent}) {
    final account = _verificationAccount();
    final initialGeneration = generation;
    return _automatic.run(
      key: account.clientId,
      isCurrent: () => account.isCurrent && (isCurrent?.call() ?? true),
      action: (check) async {
        // Recheck the captured account after every asynchronous operation.
        final me = await account.query({'@type': 'getMe'});
        check();
        if (generation != initialGeneration) {
          throw StateError('plusVerificationCancelled');
        }
        final id = me['id']?.toString();
        if (id == null || me['@type'] == 'error') {
          throw StateError('plusAccountUnavailable');
        }
        if (telegramId != id && _sessions.containsKey(id)) {
          _activate(id);
        }
        if (signedIn && telegramId == id) {
          try {
            await accessToken();
            check();
            return;
          } catch (_) {
            check();
          }
        }
        final challenge = await beginBinding();
        check();
        final link = Uri.parse(challenge.url);
        if (link.scheme != 'https' ||
            link.host != 't.me' ||
            link.pathSegments.length != 1 ||
            link.queryParameters['start'] != 'plus_${challenge.code}') {
          throw StateError('plusVerificationFailed');
        }
        final botChat = await account.query({
          '@type': 'searchPublicChat',
          'username': link.pathSegments.single,
        });
        check();
        final botId = (botChat['type'] as Map?)?['user_id'];
        if (botId == null || botChat['id'] == null) {
          throw StateError('plusVerificationFailed');
        }
        final sent = await account.query({
          '@type': 'sendBotStartMessage',
          'bot_user_id': botId,
          'chat_id': botChat['id'],
          'parameter': 'plus_${challenge.code}',
        });
        check();
        if (sent['@type'] == 'error') {
          throw StateError('plusVerificationFailed');
        }
        while (true) {
          final session = await checkBinding(
            challenge.code,
            challenge.device,
            challenge.proof,
          );
          check();
          if (generation != initialGeneration) {
            throw StateError('plusVerificationCancelled');
          }
          if (session != null) {
            if (session['tg_user_id']?.toString() != id) {
              throw StateError('plusAccountMismatch');
            }
            session['navo_display_name'] = [
              me['first_name'],
              me['last_name'],
            ].whereType<String>().where((s) => s.isNotEmpty).join(' ');
            await accept(session);
            return;
          }
          await Future<void>.delayed(const Duration(seconds: 2));
          check();
        }
      },
    );
  }

  Future<PlusExternalBinding> beginExternalPurchase({
    required String plan,
    required String channel,
  }) async {
    final account = _verificationAccount();
    final identityGeneration = generation;
    final me = await account.query({'@type': 'getMe'});
    if (!account.isCurrent || generation != identityGeneration) {
      throw StateError('plusVerificationCancelled');
    }
    final telegramId = me['id']?.toString();
    if (telegramId == null || me['@type'] == 'error') {
      throw StateError('plusAccountUnavailable');
    }
    String random() => List.generate(
      32,
      (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final proof = random();
    final device = random();
    final data = await request('auth-telegram/plus_purchase_start', {
      'proof': proof,
      'device': device,
      'telegram_id': telegramId,
      'plan': plan,
      'channel': channel,
      'account_generation': identityGeneration,
    }, authenticated: false);
    if (!account.isCurrent || generation != identityGeneration) {
      throw StateError('plusVerificationCancelled');
    }
    final token = data['token'];
    final url = data['url'];
    if (token is! String || url is! String) {
      throw StateError('plusVerificationFailed');
    }
    final link = Uri.tryParse(url);
    if (link == null ||
        link.scheme != 'https' ||
        link.host != 't.me' ||
        link.pathSegments.length != 1 ||
        link.queryParameters['start'] != 'plusbuy_$token') {
      throw StateError('plusVerificationFailed');
    }
    return PlusExternalBinding(
      token: token,
      url: url,
      proof: proof,
      device: device,
      telegramId: telegramId,
      identityGeneration: identityGeneration,
      account: account,
    );
  }

  Future<void> completeExternalBinding(PlusExternalBinding binding) async {
    final deadline = DateTime.now().add(const Duration(minutes: 2));
    while (DateTime.now().isBefore(deadline)) {
      if (!binding.account.isCurrent ||
          generation != binding.identityGeneration) {
        throw StateError('plusVerificationCancelled');
      }
      final data = await request('auth-telegram/plus_purchase_check', {
        'token': binding.token,
        'proof': binding.proof,
        'device': binding.device,
      }, authenticated: false);
      if (data['access_token'] is String) {
        if (data['tg_user_id']?.toString() != binding.telegramId) {
          throw StateError('plusAccountMismatch');
        }
        await accept(data);
        return;
      }
      if (data['status'] == 'expired') {
        throw StateError('plusVerificationTimeout');
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    throw StateError('plusVerificationTimeout');
  }

  static final shared = PlusIdentityService();
  static const _storage = FlutterSecureStorage();
  static const _legacySessionKey = 'navo.plus.session';
  static const _sessionIdsKey = 'navo.plus.session.ids';
  static String _sessionKey(String telegramId) =>
      'navo.plus.session.$telegramId';
  final Map<String, Map<String, dynamic>> _sessions = {};
  Map<String, dynamic>? _session;
  int generation = 0;
  Future<void>? _refresh;
  final Map<String, Future<void>> _accountRefreshes = {};
  Future<void> _writes = Future.value();
  String? get owner => (_session?['user'] as Map?)?['id'] as String?;
  String? get telegramId => _session?['tg_user_id']?.toString();
  bool get signedIn => owner != null;
  String? get displayName => _session?['navo_display_name'] as String?;
  Set<String> get verifiedTelegramIds => Set.unmodifiable(_sessions.keys);
  Map<String, dynamic>? sessionFor(String telegramId) => _sessions[telegramId];
  Future<void> initialize() async {
    final idsRaw = await _storage.read(key: _sessionIdsKey);
    if (idsRaw != null) {
      try {
        final ids = (jsonDecode(idsRaw) as List).cast<String>();
        for (final id in ids) {
          final raw = await _storage.read(key: _sessionKey(id));
          if (raw == null) continue;
          final session = jsonDecode(raw) as Map<String, dynamic>;
          if (session['tg_user_id']?.toString() == id &&
              (session['user'] as Map?)?['id'] is String) {
            _sessions[id] = session;
          }
        }
      } on FormatException {
        _sessions.clear();
      } on TypeError {
        _sessions.clear();
      }
    }
    final legacyRaw = await _storage.read(key: _legacySessionKey);
    if (legacyRaw != null) {
      try {
        final legacy = jsonDecode(legacyRaw) as Map<String, dynamic>;
        final id = legacy['tg_user_id']?.toString();
        if (id != null && (legacy['user'] as Map?)?['id'] is String) {
          _sessions[id] = legacy;
          await _persistSession(id, legacy);
          await _storage.delete(key: _legacySessionKey);
        }
      } on FormatException {
        // Leave an invalid legacy value inert. A later binding replaces it.
      } on TypeError {
        // Leave an invalid legacy value inert. A later binding replaces it.
      }
    }
    if (_sessions.length == 1) _activate(_sessions.keys.single, notify: false);
  }

  Future<Map<String, dynamic>> request(
    String path,
    Map<String, dynamic> body, {
    bool authenticated = true,
    bool Function()? isCurrent,
  }) async {
    return _requestWithSession(
      path,
      body,
      authenticated: authenticated,
      guardCurrentIdentity: authenticated,
      isCurrent: isCurrent,
    );
  }

  Future<Map<String, dynamic>> requestForTelegram(
    String telegramId,
    String path,
    Map<String, dynamic> body,
  ) async {
    if (!_sessions.containsKey(telegramId)) throw StateError('plusBind');
    if (((_sessions[telegramId]?['expires_at'] as num?)?.toInt() ?? 0) <
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      await _refreshSessionFor(telegramId);
    }
    return _requestWithSession(
      path,
      body,
      authenticated: true,
      session: _sessions[telegramId],
      guardCurrentIdentity: false,
    );
  }

  Future<Map<String, dynamic>> _requestWithSession(
    String path,
    Map<String, dynamic> body, {
    required bool authenticated,
    Map<String, dynamic>? session,
    required bool guardCurrentIdentity,
    bool Function()? isCurrent,
  }) async {
    final expectedGeneration = generation;
    if (!ResourceApi.isConfigured) throw StateError('plusUnavailable');
    if (authenticated) {
      session ??= _session;
      if (session == null) throw StateError('plusBind');
      if (identical(session, _session) &&
          ((_session?['expires_at'] as num?)?.toInt() ?? 0) <
              DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
        await (_refresh ??= _refreshSession()).whenComplete(
          () => _refresh = null,
        );
        session = _session;
      }
    }
    if ((guardCurrentIdentity && expectedGeneration != generation) ||
        isCurrent?.call() == false) {
      throw StateError('plusBind');
    }
    final response = await _client
        .post(
          Uri.parse('${ResourceApi.baseUrl}/functions/v1/$path'),
          headers: {
            'apikey': ResourceApi.anonKey!,
            'Content-Type': 'application/json',
            'Authorization':
                'Bearer ${authenticated ? session!['access_token'] : ResourceApi.anonKey}',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      const labels = {
        'sign_in_required': 'plusBind',
        'purchase_owned_elsewhere': 'plusPurchaseOwned',
        'store_not_configured': 'plusUnavailable',
      };
      throw StateError(labels[data['error']] ?? 'plusRequestFailed');
    }
    return data;
  }

  Future<String?> accessToken() async {
    if (!signedIn) return null;
    if (((_session?['expires_at'] as num?)?.toInt() ?? 0) <
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      await (_refresh ??= _refreshSession()).whenComplete(
        () => _refresh = null,
      );
    }
    return _session?['access_token'] as String?;
  }

  Future<String?> accessTokenFor(String telegramId) async {
    final session = _sessions[telegramId];
    if (session == null) return null;
    if (((session['expires_at'] as num?)?.toInt() ?? 0) <
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      await _refreshSessionFor(telegramId);
    }
    return _sessions[telegramId]?['access_token'] as String?;
  }

  Future<void> _refreshSession() async {
    final id = telegramId;
    if (id == null) throw StateError('plusBind');
    await _refreshSessionFor(id);
  }

  Future<void> _refreshSessionFor(String telegramId) async {
    final pending = _accountRefreshes[telegramId];
    if (pending != null) return pending;
    final refresh = _performSessionRefresh(telegramId);
    _accountRefreshes[telegramId] = refresh;
    try {
      await refresh;
    } finally {
      if (identical(_accountRefreshes[telegramId], refresh)) {
        final _ = _accountRefreshes.remove(telegramId);
      }
    }
  }

  Future<void> _performSessionRefresh(String telegramId) async {
    final existing = _sessions[telegramId];
    if (existing == null) throw StateError('plusBind');
    final refreshToken = existing['refresh_token'];
    final response = await _client
        .post(
          Uri.parse(
            '${ResourceApi.baseUrl}/auth/v1/token?grant_type=refresh_token',
          ),
          headers: {
            'apikey': ResourceApi.anonKey!,
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'refresh_token': refreshToken}),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw StateError('plusBind');
    if (_sessions[telegramId]?['refresh_token'] != refreshToken) return;
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    data['tg_user_id'] = telegramId;
    data['navo_display_name'] = existing['navo_display_name'];
    await (_writes = _writes.catchError((Object _) {}).then((_) async {
      if (_sessions[telegramId]?['refresh_token'] != refreshToken) return;
      final wasCurrent = this.telegramId == telegramId;
      _sessions[telegramId] = data;
      if (wasCurrent) _session = data;
      await _persistSession(telegramId, data);
      notifyListeners();
    }));
  }

  Future<({String code, String url, String proof, String device})>
  beginBinding() async {
    String random() => List.generate(
      32,
      (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final proof = random(), device = random();
    final data = await request('auth-telegram/plus_start', {
      'proof': proof,
      'device': device,
    }, authenticated: false);
    return (
      code: data['code'] as String,
      url: data['url'] as String,
      proof: proof,
      device: device,
    );
  }

  Future<Map<String, dynamic>?> checkBinding(
    String code,
    String device,
    String proof,
  ) async {
    final data = await request('auth-telegram/plus_check', {
      'code': code,
      'proof': proof,
      'device': device,
    }, authenticated: false);
    return data['access_token'] is String ? data : null;
  }

  Future<void> accept(
    Map<String, dynamic> session, {
    bool makeCurrent = true,
  }) async {
    if (session['access_token'] is! String ||
        (session['user'] as Map?)?['id'] is! String) {
      throw StateError('plusBind');
    }
    final id = session['tg_user_id']?.toString();
    if (id == null) throw StateError('plusBind');
    await (_writes = _writes.catchError((Object _) {}).then((_) async {
      if (makeCurrent && owner != (session['user'] as Map)['id']) {
        generation++;
      }
      _sessions[id] = session;
      if (makeCurrent) _session = session;
      await _persistSession(id, session);
    }));
    notifyListeners();
  }

  Future<void> _persistSession(
    String telegramId,
    Map<String, dynamic> session,
  ) async {
    await _storage.write(
      key: _sessionKey(telegramId),
      value: jsonEncode(session),
    );
    await _storage.write(
      key: _sessionIdsKey,
      value: jsonEncode(_sessions.keys.toList()..sort()),
    );
  }

  void activateTelegramId(String? telegramId) {
    if (telegramId == null) {
      if (_session != null) {
        generation++;
        _session = null;
        notifyListeners();
      }
      return;
    }
    _activate(telegramId);
  }

  void _activate(String telegramId, {bool notify = true}) {
    final next = _sessions[telegramId];
    if (identical(next, _session)) return;
    generation++;
    _session = next;
    if (notify) notifyListeners();
  }

  Future<void> retainLoggedInAccounts(Set<String> telegramIds) async {
    await (_writes = _writes.catchError((Object _) {}).then((_) async {
      final removed = _sessions.keys
          .where((id) => !telegramIds.contains(id))
          .toList();
      if (removed.isEmpty) return;
      for (final id in removed) {
        _sessions.remove(id);
        final _ = _accountRefreshes.remove(id);
        await _storage.delete(key: _sessionKey(id));
      }
      await _storage.write(
        key: _sessionIdsKey,
        value: jsonEncode(_sessions.keys.toList()..sort()),
      );
      if (_session != null && !telegramIds.contains(telegramId)) {
        generation++;
        _session = null;
      }
      notifyListeners();
    }));
  }

  Future<void> signOut() async {
    cancelAutomaticVerification();
    final id = telegramId;
    if (id != null) await removeTelegramId(id);
  }

  Future<void> removeTelegramId(String id) async {
    await (_writes = _writes.catchError((Object _) {}).then((_) async {
      final wasCurrent = telegramId == id;
      _sessions.remove(id);
      final _ = _accountRefreshes.remove(id);
      await _storage.delete(key: _sessionKey(id));
      if (wasCurrent) {
        generation++;
        _session = null;
      }
      await _storage.write(
        key: _sessionIdsKey,
        value: jsonEncode(_sessions.keys.toList()..sort()),
      );
    }));
    notifyListeners();
  }
}
