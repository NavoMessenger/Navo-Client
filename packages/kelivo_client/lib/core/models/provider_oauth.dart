import 'dart:convert';

export 'provider_usage.dart';

enum OAuthProvider { chatgpt, grok, kimi, claude }

const grokComposerFastModelId = 'grok-composer-2.5-fast';
const grokMediaBaseUrl = 'https://cli-chat-proxy.grok.com/v1';
const codexImageModelId = 'gpt-image-2';

// Opt in only for a personal Kelivo build. Public distribution requires
// separate provider approval. Never embed a client secret here.
const kelivoPersonalLogin = bool.fromEnvironment(
  'NAVO_KELIVO_PERSONAL_LOGIN',
  defaultValue: !bool.fromEnvironment('dart.vm.product'),
);

extension OAuthProviderInfo on OAuthProvider {
  String get displayName => switch (this) {
    OAuthProvider.chatgpt => 'ChatGPT',
    OAuthProvider.grok => 'Grok',
    OAuthProvider.kimi => 'Kimi Code',
    OAuthProvider.claude => 'Claude',
  };

  String get baseUrl => switch (this) {
    OAuthProvider.chatgpt => 'https://api.openai.com/v1',
    OAuthProvider.grok => 'https://api.x.ai/v1',
    OAuthProvider.kimi => 'https://api.kimi.com/coding/v1',
    OAuthProvider.claude => 'https://api.anthropic.com/v1',
  };

  String get clientId => switch (this) {
    OAuthProvider.chatgpt => 'dynamic_agent_client',
    // Kelivo's Grok Build public device client. Attribute this client to
    // Navo in the authorization request. A dedicated ID takes precedence.
    OAuthProvider.grok =>
      const String.fromEnvironment('NAVO_GROK_CLIENT_ID').trim().isEmpty
          ? 'b1a00492-073a-47ea-816f-4c329264a828'
          : const String.fromEnvironment('NAVO_GROK_CLIENT_ID').trim(),
    OAuthProvider.kimi =>
      const String.fromEnvironment('NAVO_KIMI_CLIENT_ID').trim().isNotEmpty
          ? const String.fromEnvironment('NAVO_KIMI_CLIENT_ID').trim()
          : kelivoPersonalLogin
          ? '17e5f671-d194-4dfb-9706-5516cb48c098'
          : '',
    OAuthProvider.claude =>
      kelivoPersonalLogin ? '9d1c250a-e61b-44d9-88ed-5944d1962f5e' : '',
  };

  String get tokenEndpoint => switch (this) {
    OAuthProvider.chatgpt => 'https://auth.openai.com/api/accounts/oauth/token',
    OAuthProvider.grok => 'https://auth.x.ai/oauth2/token',
    OAuthProvider.kimi => 'https://auth.kimi.com/api/oauth/token',
    OAuthProvider.claude => 'https://api.anthropic.com/v1/oauth/token',
  };

  String get scope => switch (this) {
    OAuthProvider.chatgpt =>
      'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct',
    OAuthProvider.grok =>
      'openid profile email offline_access grok-cli:access api:access',
    OAuthProvider.kimi => '',
    OAuthProvider.claude => 'user:profile user:inference',
  };

  String get icon => switch (this) {
    OAuthProvider.chatgpt => 'packages/Kelivo/assets/icons/openai.svg',
    OAuthProvider.grok => 'packages/Kelivo/assets/icons/grok.svg',
    OAuthProvider.kimi => 'packages/Kelivo/assets/icons/kimi-color.svg',
    OAuthProvider.claude => 'packages/Kelivo/assets/icons/claude-color.svg',
  };

  bool get usesResponsesApi =>
      this == OAuthProvider.chatgpt || this == OAuthProvider.grok;
}

/// Stored in the Navo per-account encrypted store.
class ProviderOAuthCredentials {
  const ProviderOAuthCredentials({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.sessionId,
    this.registrationId,
    this.subject,
    this.grantedScope,
    this.accountId,
    this.email,
    this.plan,
    this.deviceId,
    this.organizationId,
    this.organizationName,
    this.requiresLogin = false,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String sessionId;
  final String? registrationId;
  final String? subject;
  final String? grantedScope;
  final String? accountId;
  final String? email;
  final String? plan;
  final String? deviceId;
  final String? organizationId;
  final String? organizationName;
  final bool requiresLogin;

  bool shouldRefresh(
    DateTime now, {
    Duration leeway = const Duration(minutes: 1),
  }) => !now.add(leeway).isBefore(expiresAt);

  ProviderOAuthCredentials copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAt,
    String? accountId,
    String? email,
    String? plan,
    String? deviceId,
    String? organizationId,
    String? organizationName,
    bool? requiresLogin,
  }) => ProviderOAuthCredentials(
    accessToken: accessToken ?? this.accessToken,
    refreshToken: refreshToken ?? this.refreshToken,
    expiresAt: expiresAt ?? this.expiresAt,
    sessionId: sessionId,
    registrationId: registrationId,
    subject: subject,
    grantedScope: grantedScope,
    accountId: accountId ?? this.accountId,
    email: email ?? this.email,
    plan: plan ?? this.plan,
    deviceId: deviceId ?? this.deviceId,
    organizationId: organizationId ?? this.organizationId,
    organizationName: organizationName ?? this.organizationName,
    requiresLogin: requiresLogin ?? this.requiresLogin,
  );

  Map<String, dynamic> toJson() => {
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    if (registrationId != null) 'registrationId': registrationId,
    if (subject != null) 'subject': subject,
    if (grantedScope != null) 'grantedScope': grantedScope,
    'sessionId': sessionId,
    if (accountId != null) 'accountId': accountId,
    if (email != null) 'email': email,
    if (plan != null) 'plan': plan,
    if (deviceId != null) 'deviceId': deviceId,
    if (organizationId != null) 'organizationId': organizationId,
    if (organizationName != null) 'organizationName': organizationName,
    'requiresLogin': requiresLogin,
  };

  factory ProviderOAuthCredentials.fromJson(Map<String, dynamic> json) =>
      ProviderOAuthCredentials(
        accessToken: json['accessToken'] as String,
        refreshToken: json['refreshToken'] as String,
        expiresAt: DateTime.parse(json['expiresAt'] as String),
        registrationId: json['registrationId'] as String?,
        subject: json['subject'] as String?,
        grantedScope: json['grantedScope'] as String?,
        sessionId: json['sessionId'] as String,
        accountId: json['accountId'] as String?,
        email: json['email'] as String?,
        plan: json['plan'] as String?,
        deviceId: json['deviceId'] as String?,
        organizationId: json['organizationId'] as String?,
        organizationName: json['organizationName'] as String?,
        requiresLogin: json['requiresLogin'] == true,
      );
}

/// JWT claims are display/routing metadata, never proof of authentication.
Map<String, dynamic> oauthTokenClaims(String token) {
  try {
    final parts = token.split('.');
    if (parts.length != 3) return const {};
    final value = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    return value is Map ? value.cast<String, dynamic>() : const {};
  } catch (_) {
    return const {};
  }
}

enum ProviderOAuthFailure {
  loginRequired,
  cancelled,
  timeout,
  network,
  invalidResponse,
  denied,
  quotaExceeded,
  requestRejected,
  usageUnavailable,
}

enum ProviderOAuthStage {
  requestDeviceCode,
  waitDeviceAuthorization,
  prepareBrowser,
  browserAuthorization,
  exchangeToken,
  refreshToken,
}

enum ProviderOAuthTransportFailure {
  dns,
  tls,
  proxy,
  connection,
  connectionTimeout,
  sendTimeout,
  receiveTimeout,
  requestTimeout,
  unknown,
}

class ProviderOAuthException implements Exception {
  const ProviderOAuthException(
    this.kind, {
    this.providerId,
    this.statusCode,
    this.code,
    this.message,
    this.stage,
    this.transportFailure,
  });
  final ProviderOAuthFailure kind;
  final String? providerId;
  final int? statusCode;
  final String? code;
  final ProviderOAuthStage? stage;
  final ProviderOAuthTransportFailure? transportFailure;

  /// Sanitized server explanation; token responses are never copied here.
  final String? message;

  ProviderOAuthException atStage(ProviderOAuthStage value) => stage != null
      ? this
      : ProviderOAuthException(
          kind,
          providerId: providerId,
          statusCode: statusCode,
          code: code,
          message: message,
          stage: value,
          transportFailure: transportFailure,
        );

  @override
  String toString() =>
      'OAuth: ${kind.name}'
      '${stage == null ? '' : ' [${stage!.name}]'}'
      '${transportFailure == null ? '' : ' [${transportFailure!.name}]'}'
      '${statusCode == null ? '' : ' (HTTP $statusCode)'}';
}
