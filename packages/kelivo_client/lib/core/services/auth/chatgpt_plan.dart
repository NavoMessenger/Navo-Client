part of 'provider_oauth_adapter.dart';

/// OpenAI SIWC for a locally running, open-source client. The bootstrap ID
/// is never a credential, and is not accepted for exchange or renewal.
class ChatGptOAuthAdapter extends ProviderOAuthAdapter {
  ChatGptOAuthAdapter({this.previous, String? clientVersion});
  final ProviderOAuthCredentials? previous;
  @override
  OAuthProvider get provider => OAuthProvider.chatgpt;
  static const _issuer = 'https://auth.openai.com';
  static const _resource = 'https://api.openai.com/v1';
  static const _invalid = ProviderOAuthException(
    ProviderOAuthFailure.invalidResponse,
  );
  static const _renew = ProviderOAuthException(
    ProviderOAuthFailure.loginRequired,
  );
  static bool _isIssued(String? value) =>
      value != null &&
      value != OAuthProvider.chatgpt.clientId &&
      RegExp(r'^[A-Za-z0-9._-]{1,256}$').hasMatch(value);
  static bool _hasGrant(String? scope) {
    final granted = scope?.split(' ').toSet() ?? {};
    return granted.containsAll({
      'resource.invoke',
      'chatgpt.tokens.use.direct',
    });
  }

  static bool authorized(ProviderOAuthCredentials c) =>
      _isIssued(c.registrationId) &&
      c.subject?.isNotEmpty == true &&
      _hasGrant(c.grantedScope);

  static Future<String> _host() async {
    final owner = ClientAccess.current;
    final file = File('${owner.directory.parent.path}/chatgpt-host');
    if (await file.exists()) {
      final value = await file.readAsString();
      if (RegExp(r'^urn:uuid:[0-9a-f-]{36}$').hasMatch(value)) return value;
    }
    final id = 'urn:uuid:${const Uuid().v4()}';
    owner.check();
    await file.writeAsString(id, flush: true);
    return id;
  }

  @override
  Future<ProviderOAuthCredentials> login(
    OAuthWire wire,
    OAuthCancellation cancellation,
    OAuthPromptHandler onPrompt, {
    bool deviceCode = false,
    OAuthUrlLauncher? launcher,
  }) async {
    final state = oauthRandomString(32);
    final nonce = oauthRandomString(32);
    final verifier = oauthRandomString(48);
    final host = await _host();
    final prior = previous?.registrationId;
    cancellation.check();
    final callback = await openOAuthCallback(
      Uri.parse(_issuer),
      loopbackRedirect: Uri.parse('http://127.0.0.1:0/auth/callback'),
      expectedState: state,
    );
    unawaited(
      cancellation.whenCancelled
          .then((_) => callback.close())
          .catchError((_) {}),
    );
    try {
      cancellation.check();
      final url = Uri.parse('$_issuer/api/accounts/authorize').replace(
        queryParameters: {
          'client_id': prior ?? provider.clientId,
          if (prior == null) 'agent_name_hint': 'Navo',
          'ext_agent_host_id': host,
          'response_type': 'code',
          'redirect_uri': callback.redirectUri.toString(),
          'scope': provider.scope,
          'resource': _resource,
          'state': state,
          'nonce': nonce,
          'code_challenge_method': 'S256',
          'code_challenge': oauthPkceChallenge(verifier),
        },
      );
      await onPrompt(OAuthLoginPrompt(url: url, browserAuthorization: true));
      final result = await callback.authorize(
        url,
        const Duration(minutes: 5),
        launcher ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication),
      );
      cancellation.check();
      final params = result.queryParameters;
      if (params['state'] != state ||
          (params.containsKey('iss') && params['iss'] != _issuer) ||
          (result.queryParametersAll['client_id']?.length ?? 0) > 1)
        throw _invalid;
      if (params.containsKey('error'))
        throw const ProviderOAuthException(ProviderOAuthFailure.denied);
      final client = params['client_id'] ?? prior;
      if (!_isIssued(client) ||
          (prior != null && client != prior) ||
          params['code'] == null)
        throw _invalid;
      final reply = await wire.request(
        provider.tokenEndpoint,
        form: {
          'client_id': client!,
          'grant_type': 'authorization_code',
          'code': params['code']!,
          'code_verifier': verifier,
          'resource': _resource,
          'redirect_uri': callback.redirectUri.toString(),
        },
      );
      cancellation.check();
      return await _read(wire, reply, client, nonce: nonce, stored: previous);
    } finally {
      await callback.close();
    }
  }

  /// Only keys from the pinned issuer may participate in OIDC verification.
  Future<Map<String, dynamic>> _claims(
    OAuthWire wire,
    String token,
    String client,
    String? nonce,
  ) async {
    try {
      final parts = token.split('.');
      if (parts.length != 3 || token.length > 65536) throw _invalid;
      final h =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts.first))),
              )
              as Map;
      if (h['alg'] != 'RS256' ||
          h['kid'] is! String ||
          ['jku', 'jwk', 'x5u', 'x5c', 'crit'].any(h.containsKey))
        throw _invalid;
      final response = await wire.request('$_issuer/.well-known/jwks.json');
      if (!response.ok) throw _invalid;
      final keys = (response.data['keys'] as List).whereType<Map>().where(
        (k) =>
            k['kid'] == h['kid'] &&
            k['kty'] == 'RSA' &&
            (k['use'] ?? 'sig') == 'sig' &&
            (k['alg'] ?? 'RS256') == 'RS256',
      );
      final store = JsonWebKeyStore()
        ..addKey(JsonWebKey.fromJson(keys.single.cast<String, dynamic>()));
      final verified = await JsonWebToken.decodeAndVerify(
        token,
        store,
        allowedArguments: ['RS256'],
      );
      final claims = verified.claims.toJson();
      final aud = claims['aud'];
      final now = clock.now().millisecondsSinceEpoch ~/ 1000;
      if (claims['iss'] != _issuer ||
          !(aud == client ||
              (aud is List &&
                  aud.contains(client) &&
                  (aud.length == 1 || claims['azp'] == client))) ||
          (claims.containsKey('azp') && claims['azp'] != client) ||
          claims['exp'] is! num ||
          claims['exp'] <= now ||
          (claims['nbf'] != null && claims['nbf'] > now + 30) ||
          (claims['iat'] != null && claims['iat'] > now + 30) ||
          (nonce != null && claims['nonce'] != nonce) ||
          claims['sub'] is! String ||
          (claims['sub'] as String).isEmpty)
        throw _invalid;
      return claims;
    } catch (_) {
      throw _invalid;
    }
  }

  Future<ProviderOAuthCredentials> _read(
    OAuthWire wire,
    OAuthWireResponse reply,
    String id, {
    ProviderOAuthCredentials? stored,
    String? nonce,
  }) async {
    if (!reply.ok) {
      if (reply.data['error'] == 'invalid_grant' || reply.status == 401)
        throw _renew;
      throw ProviderOAuthException(
        ProviderOAuthFailure.requestRejected,
        statusCode: reply.status,
      );
    }
    final data = reply.data;
    final fresh = nonce != null;
    final scopes =
        oauthString(data['scope']) ?? (fresh ? null : stored?.grantedScope);
    if (!_hasGrant(scopes))
      throw const ProviderOAuthException(ProviderOAuthFailure.denied);
    final token = oauthString(data['id_token']);
    if (fresh && token == null) throw _invalid;
    final claims = token == null
        ? <String, dynamic>{}
        : await _claims(wire, token, id, nonce);
    final subject = claims['sub'] as String? ?? stored?.subject;
    if (subject == null ||
        (stored?.subject != null && stored!.subject != subject))
      throw _invalid;
    final access = oauthString(data['access_token']);
    final refresh =
        oauthString(data['refresh_token']) ??
        (fresh ? null : stored?.refreshToken);
    final seconds = oauthNumber(data['expires_in'])?.toInt();
    if (access == null ||
        refresh == null ||
        seconds == null ||
        seconds <= 0 ||
        (data['token_type'] ?? 'Bearer').toString().toLowerCase() != 'bearer')
      throw _invalid;
    return ProviderOAuthCredentials(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: clock.now().add(Duration(seconds: seconds)),
      sessionId: fresh ? const Uuid().v4() : stored!.sessionId,
      email: oauthString(claims['email']) ?? stored?.email,
      registrationId: id,
      subject: subject,
      grantedScope: scopes,
    );
  }

  @override
  Future<ProviderOAuthCredentials> refresh(
    OAuthWire wire,
    ProviderOAuthCredentials stored,
  ) async {
    if (!authorized(stored)) throw _renew;
    final reply = await wire.request(
      provider.tokenEndpoint,
      form: {
        'grant_type': 'refresh_token',
        'client_id': stored.registrationId!,
        'refresh_token': stored.refreshToken,
        'resource': _resource,
      },
    );
    return _read(wire, reply, stored.registrationId!, stored: stored);
  }

  static Future<void> revokeSession(
    OAuthWire wire,
    ProviderOAuthCredentials stored,
  ) async {
    if (!_isIssued(stored.registrationId)) return;
    await wire.request(
      '$_issuer/api/accounts/oauth/revoke',
      form: {
        'client_id': stored.registrationId!,
        'token_type_hint': 'refresh_token',
        'token': stored.refreshToken,
      },
      timeout: const Duration(seconds: 5),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> models(
    OAuthWire wire,
    ProviderOAuthCredentials credentials,
  ) async {
    if (!authorized(credentials)) throw _renew;
    final data = await get(wire, '$_resource/models', credentials);
    if (data['models'] is! List) throw _invalid;
    return [
      for (final row in (data['models'] as List).whereType<Map>())
        if (row['visibility'] == 'list' && oauthString(row['slug']) != null)
          {...row.cast<String, dynamic>(), 'id': row['slug']},
    ];
  }

  @override
  Future<ProviderUsageSnapshot> usage(
    OAuthWire wire,
    ProviderOAuthCredentials credentials, {
    ProviderUsageSnapshot? previous,
  }) async => ProviderUsageSnapshot(
    windows: const [],
    fetchedAt: clock.now(),
    plan: provider.displayName,
  );
}
