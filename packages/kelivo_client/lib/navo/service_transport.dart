import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'access.dart';

/// For streaming clients that need package:http's abortable requests. Capture
/// the owner at construction so a queued upload cannot use another account.
final class ServiceTransport extends http.BaseClient {
  ServiceTransport(this.owner) {
    owner.track(close);
  }

  final ClientAccess owner;
  final _client = http.Client();
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw StateError('ai_service_closed');
    request.followRedirects = false;
    owner.beforeRequest(request);
    return _client.send(request);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    owner.untrack(close);
    _client.close();
  }

  /// One reservation per live audio connection. Revoke both the handshake
  /// and an established socket, including a connection winning a close race.
  static Future<WebSocket> connect(
    ClientAccess owner,
    Uri uri,
    Map<String, dynamic> headers, {
    HttpClient? handshake,
  }) async {
    if (uri.scheme != 'wss' && uri.scheme != 'ws') {
      throw StateError('ai_insecure_endpoint');
    }
    owner.beforeEndpoint(
      uri.replace(scheme: uri.scheme == 'ws' ? 'http' : 'https'),
    );
    final client = handshake ?? HttpClient();
    var cancelled = false;
    WebSocket? socket;
    void cancel() {
      cancelled = true;
      client.close(force: true);
      unawaited(socket?.close().catchError((Object _) {}));
    }

    owner.track(cancel);
    try {
      final connection = await WebSocket.connect(
        uri.toString(),
        headers: headers,
        customClient: client,
      );
      socket = connection;
      if (cancelled || !owner.valid) {
        cancel();
        throw StateError('inactive_ai_account');
      }
      unawaited(
        connection.done.then<void>(
          (_) => owner.untrack(cancel),
          onError: (Object _) => owner.untrack(cancel),
        ),
      );
      return connection;
    } catch (_) {
      owner.untrack(cancel);
      rethrow;
    } finally {
      if (handshake == null) client.close();
    }
  }
}
