import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A capability tied to one Navo account activation. Never pass a Telegram ID,
/// chat or return target through this interface.
final class ClientAccess {
  ClientAccess({
    required this.directory,
    required this.namespace,
    required this.isCurrent,
    required this.reserve,
    this.fresh = false,
    this.reload,
    this.mediaError,
    this.importLabel,
    this.updateLabel,
    this.backgroundLabel,
    this.resolveCredential,
    this.paused,
  });

  final String Function()? importLabel;
  final String Function()? updateLabel;
  final String Function()? backgroundLabel;
  static const credentialReference = 'navo-personal-reference';
  final String? Function(Uri)? resolveCredential;
  final bool Function()? paused;
  final bool fresh;
  final void Function()? reload;
  final String Function()? mediaError;
  final Directory directory;
  final String namespace;
  final bool Function() isCurrent;
  final bool Function() reserve;
  static ClientAccess? _active;
  static ClientAccess? get active => _active;
  static ClientAccess get current {
    final owner = _active;
    if (owner == null) throw StateError('inactive_ai_account');
    owner.check();
    return owner;
  }

  final String runtimeToken = DateTime.now().microsecondsSinceEpoch.toString();
  bool visible = true;
  // The host binds this to the selected, persistent conversation only.
  bool Function(String? conversationId)? diagnosticScope;
  bool permitsDiagnostics([String? conversationId]) =>
      valid && (diagnosticScope?.call(conversationId) ?? true);
  HttpOverrides? networkProxy;
  bool _revoked = false;
  final _closers = <void Function()>{};
  bool get valid => !_revoked && identical(_active, this) && isCurrent();
  void activate() {
    if (_revoked || !isCurrent() || _active != null) {
      throw StateError('inactive_ai_account');
    }
    _active = this;
  }

  void check() {
    if (!valid) throw StateError('inactive_ai_account');
  }

  void track(void Function() close) {
    check();
    _closers.add(close);
  }

  void untrack(void Function() close) => _closers.remove(close);

  void Function()? onWindowRelease;
  void revoke() {
    onWindowRelease?.call();
    onWindowRelease = null;
    _revoked = true;
    networkProxy = null;
    if (identical(_active, this)) _active = null;
    cancelRequests();
  }

  void cancelRequests() {
    for (final close in _closers.toList()) {
      try {
        close();
      } catch (_) {}
    }
    _closers.clear();
  }

  static bool allowedEndpoint(Uri uri) =>
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      (uri.scheme == 'https' || (uri.scheme == 'http' && isLoopback(uri)));

  static bool isLoopback(Uri uri) =>
      const {'localhost', '127.0.0.1', '::1'}.contains(uri.host.toLowerCase());

  // Invoked for every real attempt, including tool continuations and retries.
  void beforeRequest(http.BaseRequest request, {bool oauthControl = false}) {
    final uri = request.url;
    if (oauthControl && _isSubscriptionControl(request.method, uri)) {
      _checkEndpoint(uri);
      return;
    }
    beforeEndpoint(uri);
  }

  // Only the private OAuth transport calls these fixed, non-inference endpoints.
  // Custom providers and actual generation requests still reserve every attempt.
  static bool _isSubscriptionControl(String method, Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      !uri.hasFragment &&
      switch ((method, uri.host, uri.path)) {
        (
          'POST',
          'auth.kimi.com',
          '/api/oauth/device_authorization' || '/api/oauth/token',
        ) ||
        ('GET', 'api.kimi.com', '/coding/v1/models' || '/coding/v1/usages') ||
        (
          'POST',
          'api.anthropic.com' || 'platform.claude.com',
          '/v1/oauth/token',
        ) ||
        (
          'GET',
          'api.anthropic.com',
          '/v1/models' ||
              '/api/oauth/usage' ||
              '/api/oauth/profile' ||
              '/api/claude_cli/bootstrap',
        ) => true,
        _ => false,
      };

  void _checkEndpoint(Uri uri) {
    check();
    if (!allowedEndpoint(uri)) {
      throw StateError('ai_insecure_endpoint');
    }
    if (paused?.call() == true) throw StateError('ai_paused');
  }

  void beforeEndpoint(Uri uri) {
    _checkEndpoint(uri);
    if (!reserve()) throw StateError('ai_request_unavailable');
  }

  void applyCredential(Uri endpoint, Map<String, String> headers) {
    check();
    for (final name in headers.keys.toList()) {
      if (headers[name] != 'Bearer $credentialReference') continue;
      final value = resolveCredential?.call(endpoint);
      if (name.toLowerCase() != 'authorization' ||
          value == null ||
          value.isEmpty) {
        throw StateError('ai_endpoint_changed');
      }
      headers[name] = 'Bearer $value';
    }
  }
}

/// Sensitive settings are never serialized through the chat database or its
/// snapshots. The host supplies a per-account secure store.
abstract interface class ClientSecrets {
  Future<Map<String, Object>> read();
  Future<void> write(Map<String, Object> values);
  static bool protects(String key) =>
      const {
        'provider_configs_v1',
        'providers_order_v1',
        'mcp_servers_v1',
        'environment_variables_v1',
        'search_services_v1',
        'tts_services_v1',
        'asr_services_v1',
        'webdav_config_v1',
        's3_config_v1',
        'global_proxy_username_v1',
        'global_proxy_password_v1',
      }.contains(key) ||
      key.contains('oauth') ||
      key.contains('api_key') ||
      key.contains('password') ||
      key.contains('secret') ||
      key.contains('receipt_key');
}
