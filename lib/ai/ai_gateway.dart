//
//  ai_gateway.dart
//
//  Single hardened gateway for every Navo AI feature: layered timeouts,
//  retry with backoff, a session circuit breaker, daily usage tracking, and
//  SSE streaming with classified errors. Feature APIs keep their prompts and
//  call [complete] / [streamComplete] instead of talking to HTTP directly.
//

import 'dart:async';
import 'telegram/runtime.dart';
import 'telegram/preferences.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

import '../summary/summary_controller.dart';

enum AiErrorKind {
  notConfigured,
  network,
  auth,
  quota,
  modelNotFound,
  rateLimited,
  timeout,
  server,
  empty,
  cancelled,
}

class AiGatewayException implements Exception {
  AiGatewayException(this.kind, this.message, {this.retryable = false});

  final AiErrorKind kind;
  final String message;
  final bool retryable;

  @override
  String toString() => message;
}

class AiGateway {
  AiGateway._();

  static const firstByteTimeout = Duration(seconds: 12);
  static const totalTimeout = Duration(seconds: 45);
  static const maxAttempts = 3;
  static const maxResponseBytes = 4 * 1024 * 1024;
  static const maxSseEventChars = 256 * 1024;
  static const maxOutputChars = 1024 * 1024;

  // Session circuit breaker: after a burst of failures, briefly refuse new
  // requests instead of hammering a dead endpoint.
  static const breakerThreshold = 3;
  static const breakerCooldown = Duration(seconds: 30);
  static int _consecutiveFailures = 0;
  static DateTime? _breakerUntil;

  static bool get breakerOpen =>
      _breakerUntil != null && DateTime.now().isBefore(_breakerUntil!);

  @visibleForTesting
  static void resetCircuitForTesting() {
    _consecutiveFailures = 0;
    _breakerUntil = null;
  }

  static void _noteFailure() {
    _consecutiveFailures += 1;
    if (_consecutiveFailures >= breakerThreshold) {
      _breakerUntil = DateTime.now().add(breakerCooldown);
    }
  }

  static void _noteSuccess() {
    _consecutiveFailures = 0;
    _breakerUntil = null;
  }

  static AiErrorKind _classify(int? status, String body, Object? error) {
    if (error is TimeoutException) return AiErrorKind.timeout;
    if (error is SocketException || error is HttpException) {
      return AiErrorKind.network;
    }
    if (status == null) return AiErrorKind.network;
    if (status == 401 || status == 403) return AiErrorKind.auth;
    if (status == 429) return AiErrorKind.rateLimited;
    if (status == 402 || body.contains('insufficient_quota')) {
      return AiErrorKind.quota;
    }
    if (status == 400 &&
        (body.contains('model_not_found') ||
            body.contains('does not exist') ||
            body.contains('not found'))) {
      return AiErrorKind.modelNotFound;
    }
    if (status == 408 || status == 504) return AiErrorKind.timeout;
    return AiErrorKind.server;
  }

  static bool _retryableFor(AiErrorKind kind) =>
      kind == AiErrorKind.network ||
      kind == AiErrorKind.timeout ||
      kind == AiErrorKind.rateLimited ||
      kind == AiErrorKind.server;

  @visibleForTesting
  static Map<String, dynamic> requestBodyForTesting(
    SummaryController controller, {
    bool stream = false,
    double temperature = 0.2,
  }) => _AiRequestConfig(controller).payload(
    system: 'synthetic system',
    user: 'synthetic input',
    temperature: temperature,
    stream: stream,
  );

  /// A manual probe uses synthetic text even while the assistant is off.
  static Future<void> testConnection(SummaryController controller) async {
    _assertCanRun(controller, probe: true);
    final config = _AiRequestConfig(controller, maxTokens: 128);
    await _post(
      controller: controller,
      probe: true,
      config: config,
      system: 'Reply with the single word OK.',
      user: 'Connection test.',
      temperature: 0,
      timeout: config.isNvidiaReasoning
          ? const Duration(seconds: 60)
          : totalTimeout,
    );
    config.verify(controller, probe: true);
    controller.recordAiUsage(
      inputChars: 0,
      outputChars: 0,
      tokens: config.tokens,
    );
    _noteSuccess();
  }

  /// One-shot completion with retry + breaker + usage tracking. Errors are classified.
  static Future<String> complete({
    TelegramTask task = TelegramTask.summary,
    required SummaryController controller,
    required String system,
    required String user,
    double temperature = 0.2,
    bool allowRetry = false,
    int? maxTokens,
    Duration? timeout,
  }) async {
    if (controller.integrated) {
      return TelegramRuntime.stream(
        controller,
        task,
        system,
        user,
        temperature,
        timeout,
        maxTokens,
      ).join();
    }
    _assertCanRun(controller);
    final config = _AiRequestConfig(controller, maxTokens: maxTokens);
    final budget =
        timeout ??
        (config.isNvidiaReasoning
            ? const Duration(seconds: 180)
            : totalTimeout);
    final elapsed = Stopwatch()..start();
    var attempts = 0;
    while (true) {
      if (attempts > 0) {
        config.verify(controller);
        _assertCanRun(controller);
      }
      attempts += 1;
      try {
        final text = await _post(
          controller: controller,
          config: config,
          system: system,
          user: user,
          temperature: temperature,
          timeout: budget - elapsed.elapsed,
        );
        config.verify(controller);
        controller.recordAiUsage(
          inputChars: user.length,
          outputChars: text.length,
          tokens: config.tokens,
        );
        _noteSuccess();
        return text;
      } on AiGatewayException catch (e) {
        if (e.retryable && allowRetry && attempts < maxAttempts) {
          final backoff = Duration(milliseconds: 400 * attempts);
          if (elapsed.elapsed + backoff >= budget) {
            _noteFailure();
            throw AiGatewayException(AiErrorKind.timeout, 'timeout');
          }
          await Future<void>.delayed(backoff);
          continue;
        }
        _noteFailure();
        rethrow;
      }
    }
  }

  /// SSE streaming completion. Never retries mid-stream; the caller can
  /// cancel the subscription (the underlying HTTP request is closed).
  static Stream<String> streamComplete({
    TelegramTask task = TelegramTask.summary,
    required SummaryController controller,
    required String system,
    required String user,
    double temperature = 0.2,
    Duration? timeout,
  }) {
    if (controller.integrated) {
      return TelegramRuntime.stream(
        controller,
        task,
        system,
        user,
        temperature,
        timeout,
        null,
      );
    }
    HttpClient? activeClient;
    StreamSubscription<String>? subscription;
    late final StreamController<String> output;
    output = StreamController<String>(
      onListen: () {
        subscription =
            _streamComplete(
              controller: controller,
              system: system,
              user: user,
              temperature: temperature,
              timeout:
                  timeout ??
                  (controller.usesNvidiaReasoning
                      ? const Duration(seconds: 180)
                      : totalTimeout),
              registerClient: (client) => activeClient = client,
            ).listen(
              output.add,
              onError: output.addError,
              onDone: () => unawaited(output.close()),
            );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () async {
        // Async generators cannot abort an awaited first response on their
        // own. Close the owned request before waiting for generator cleanup.
        activeClient?.close(force: true);
        try {
          await subscription?.cancel();
        } catch (_) {
          // Aborting an awaited first response can surface its socket error
          // through cancel(). Cancellation itself must remain successful.
        }
      },
    );
    return output.stream;
  }

  static Stream<String> _streamComplete({
    required SummaryController controller,
    required String system,
    required String user,
    required double temperature,
    required Duration timeout,
    required void Function(HttpClient) registerClient,
  }) async* {
    _assertCanRun(controller);
    final config = _AiRequestConfig(controller);
    final client = HttpClient()..connectionTimeout = firstByteTimeout;
    final stageTimeout = timeout < firstByteTimeout
        ? timeout
        : firstByteTimeout;
    registerClient(client);
    final text = StringBuffer();
    var expired = false;
    final deadline = Timer(timeout, () {
      expired = true;
      client.close(force: true);
    });
    try {
      final base = config.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/chat/completions');
      final request = await client.postUrl(uri).timeout(stageTimeout);
      config.verify(controller);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${config.apiKey}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      request.add(
        utf8.encode(
          jsonEncode(
            config.payload(
              system: system,
              user: user,
              temperature: temperature,
              stream: true,
            ),
          ),
        ),
      );
      final response = await request.close().timeout(
        config.isNvidiaReasoning ? timeout : stageTimeout,
      );
      if (response.statusCode != 200) {
        final body = await _boundedResponse(
          response,
        ).transform(utf8.decoder).join().timeout(timeout);
        final kind = _classify(response.statusCode, body, null);
        throw AiGatewayException(
          kind,
          _errorBody(body),
          retryable: _retryableFor(kind),
        );
      }

      var buffer = '';
      var done = false;
      var finished = false;
      await for (final chunk in _boundedResponse(
        response,
      ).transform(utf8.decoder).timeout(timeout)) {
        // SSE permits CRLF, including CR and LF split across network chunks.
        buffer = (buffer + chunk).replaceAll('\r\n', '\n');
        while (!done) {
          final sep = buffer.indexOf('\n\n');
          if (sep < 0) break;
          if (sep > maxSseEventChars) _responseTooLarge();
          final raw = buffer.substring(0, sep);
          buffer = buffer.substring(sep + 2);
          for (final line in raw.split('\n')) {
            final trimmed = line.trim();
            if (!trimmed.startsWith('data:')) continue;
            final data = trimmed.substring(5).trim();
            if (data == '[DONE]') {
              done = true;
              break;
            }
            dynamic payload;
            try {
              payload = jsonDecode(data);
            } on FormatException {
              continue;
            }
            if (payload is Map) {
              if (payload['error'] != null) {
                throw AiGatewayException(
                  AiErrorKind.server,
                  'stream_error',
                  retryable: true,
                );
              }
              config.readUsage(payload);
              final choices = payload['choices'];
              if (choices is List &&
                  choices.isNotEmpty &&
                  choices.first is Map) {
                final finish = (choices.first as Map)['finish_reason'];
                if (finish == 'length' || finish == 'content_filter') {
                  throw AiGatewayException(
                    AiErrorKind.server,
                    'incomplete',
                    retryable: true,
                  );
                }
                if (finish == 'stop' || finish == 'tool_calls') finished = true;
              }
            }
            final delta = _deltaText(data);
            if (delta == null || delta.isEmpty) continue;
            {
              if (text.length + delta.length > maxOutputChars)
                _responseTooLarge();
              text.write(delta);
              config.verify(controller);
              yield delta;
            }
          }
        }
        if (buffer.length > maxSseEventChars) _responseTooLarge();
        if (done) break;
      }
      if (expired) {
        throw AiGatewayException(
          AiErrorKind.timeout,
          'timeout',
          retryable: true,
        );
      }
      if (!done && !finished && text.isNotEmpty) {
        throw AiGatewayException(
          AiErrorKind.server,
          'incomplete',
          retryable: true,
        );
      }
      if (text.isEmpty) {
        throw AiGatewayException(AiErrorKind.empty, 'empty');
      }
      config.verify(controller);
      controller.recordAiUsage(
        inputChars: user.length,
        outputChars: text.length,
        tokens: config.tokens,
      );
      _noteSuccess();
    } on AiGatewayException {
      rethrow;
    } catch (e) {
      final kind = expired ? AiErrorKind.timeout : _classify(null, '', e);
      throw AiGatewayException(kind, '$e', retryable: _retryableFor(kind));
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }

  static void _assertCanRun(
    SummaryController controller, {
    bool probe = false,
  }) {
    if (breakerOpen) {
      throw AiGatewayException(AiErrorKind.server, 'temporarily unavailable');
    }
    if (!(probe ? controller.hasConfiguration : controller.isConfigured)) {
      throw AiGatewayException(AiErrorKind.notConfigured, 'not_configured');
    }
    if (!controller.tryReserveAiRequest()) {
      throw AiGatewayException(AiErrorKind.cancelled, 'ai_paused');
    }
  }

  static Future<String> _post({
    required _AiRequestConfig config,
    required SummaryController controller,
    bool probe = false,
    required String system,
    required String user,
    required double temperature,
    required Duration timeout,
  }) async {
    if (timeout <= Duration.zero) {
      throw AiGatewayException(AiErrorKind.timeout, 'timeout');
    }
    final client = HttpClient()..connectionTimeout = firstByteTimeout;
    final stageTimeout = timeout < firstByteTimeout
        ? timeout
        : firstByteTimeout;
    var expired = false;
    final deadline = Timer(timeout, () {
      expired = true;
      client.close(force: true);
    });
    try {
      final base = config.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/chat/completions');
      final request = await client.postUrl(uri).timeout(stageTimeout);
      config.verify(controller, probe: probe);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${config.apiKey}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.add(
        utf8.encode(
          jsonEncode(
            config.payload(
              system: system,
              user: user,
              temperature: temperature,
              stream: false,
            ),
          ),
        ),
      );
      final response = await request.close().timeout(
        config.isNvidiaReasoning ? timeout : stageTimeout,
      );
      final body = await _boundedResponse(
        response,
      ).transform(utf8.decoder).join().timeout(timeout);
      if (response.statusCode != 200) {
        final kind = _classify(response.statusCode, body, null);
        throw AiGatewayException(
          kind,
          _errorBody(body),
          retryable: _retryableFor(kind),
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw AiGatewayException(AiErrorKind.server, 'unexpected response');
      }
      config.readUsage(decoded);
      final choices = decoded['choices'];
      Object? content;
      if (choices is List && choices.isNotEmpty && choices.first is Map) {
        final message = (choices.first as Map)['message'];
        content = message is Map ? message['content'] : null;
      }
      final text = content is String ? content.trim() : '';
      if (text.length > maxOutputChars) _responseTooLarge();
      if (text.isEmpty) {
        throw AiGatewayException(AiErrorKind.empty, 'empty');
      }
      return text;
    } on AiGatewayException {
      rethrow;
    } catch (e) {
      final kind = expired ? AiErrorKind.timeout : _classify(null, '', e);
      throw AiGatewayException(kind, '$e', retryable: _retryableFor(kind));
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }

  static Stream<List<int>> _boundedResponse(
    HttpClientResponse response,
  ) async* {
    var received = 0;
    await for (final chunk in response) {
      received += chunk.length;
      if (received > maxResponseBytes) _responseTooLarge();
      yield chunk;
    }
  }

  static Never _responseTooLarge() => throw AiGatewayException(
    AiErrorKind.server,
    'response_too_large',
    retryable: false,
  );

  static String? _deltaText(String data) {
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return null;
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final first = choices.first;
      if (first is! Map) return null;
      final delta = first['delta'];
      if (delta is Map && delta['content'] is String) {
        return delta['content'] as String;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _errorBody(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map) {
          final msg = err['message'];
          if (msg is String && msg.trim().isNotEmpty) return msg.trim();
        }
      }
    } catch (_) {}
    final t = body.trim();
    return t.isEmpty ? 'request failed' : t;
  }
}

/// A retry is still the same request, even if settings change while awaiting
/// network I/O. Never read mutable endpoint/model/credentials after it starts.
class _AiRequestConfig {
  _AiRequestConfig(SummaryController controller, {this.maxTokens})
    : generation = controller.generation,
      baseUrl = controller.baseUrl,
      model = controller.model,
      apiKey = controller.effectiveApiKey;
  final int generation;
  final int? maxTokens;
  int? tokens;
  void readUsage(Map data) {
    final usage = data['usage'];
    if (usage is Map && usage['total_tokens'] is int)
      tokens = usage['total_tokens'];
  }

  void verify(SummaryController c, {bool probe = false}) {
    if (generation != c.generation ||
        !(probe ? c.hasConfiguration : c.isConfigured) ||
        baseUrl != c.baseUrl ||
        model != c.model ||
        apiKey != c.effectiveApiKey)
      throw AiGatewayException(AiErrorKind.cancelled, 'changed');
  }

  final String baseUrl, model, apiKey;
  bool get isNvidiaReasoning =>
      baseUrl.replaceAll(RegExp(r'/+$'), '') ==
          SummaryController.defaultBaseUrl &&
      model == SummaryController.defaultModel;
  Map<String, dynamic> payload({
    required String system,
    required String user,
    required double temperature,
    required bool stream,
  }) => {
    'model': model,
    'temperature': isNvidiaReasoning ? 0.6 : temperature,
    'stream': stream,
    if (!isNvidiaReasoning && maxTokens != null) 'max_tokens': maxTokens,
    if (isNvidiaReasoning) ...{
      'max_tokens': maxTokens ?? 65536,
      if (maxTokens == null) 'reasoning_budget': 16384,
      'top_p': 0.95,
    },
    'messages': [
      {'role': 'system', 'content': system},
      {'role': 'user', 'content': user},
    ],
  };
}
