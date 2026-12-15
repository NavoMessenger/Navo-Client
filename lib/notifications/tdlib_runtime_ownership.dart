import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

/// Lets an Android FCM background isolate hand a payload to the already-live
/// TDLib runtime. Starting a second TDLib client for the same database in a
/// background engine is unsafe; when no foreground runtime exists, the caller
/// may create a short-lived isolated runtime instead.
class TdlibRuntimeOwnership {
  TdlibRuntimeOwnership._();

  static final shared = TdlibRuntimeOwnership._();
  static const _portName = 'im.navo.app.tdlib-runtime-owner';

  ReceivePort? _port;
  Future<bool> Function(String, String?, String?)? _actionHandler;
  Future<bool> Function(String payload, String deliveryId)? _handler;

  void activate({
    required Future<bool> Function(String payload, String deliveryId) handler,
    Future<bool> Function(String, String?, String?)? actionHandler,
  }) {
    _actionHandler = actionHandler;
    _handler = handler;
    if (_port != null) return;
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen((Object? message) {
      if (message is! Map) return;
      final payload = message['payload']?.toString();
      final deliveryId = message['delivery_id']?.toString();
      final reply = message['reply'];
      if (payload == null || deliveryId == null || reply is! SendPort) return;
      unawaited(() async {
        var handled = false;
        try {
          if (message['action'] case final String action) {
            handled =
                await _actionHandler?.call(
                  payload,
                  action,
                  message['input'] as String?,
                ) ??
                false;
          } else {
            handled = await _handler?.call(payload, deliveryId) ?? false;
          }
        } catch (_) {
          handled = false;
        }
        reply.send(handled);
      }());
    });
    _port = port;
  }

  void deactivate() {
    _actionHandler = null;
    _handler = null;
    final port = _port;
    _port = null;
    port?.close();
    IsolateNameServer.removePortNameMapping(_portName);
  }

  /// Keep advertising ownership while TDLib is closing, but decline new work.
  /// Removing the port before database release would let a background engine
  /// conclude that it may open a second client for the same database.
  void beginShutdown() {
    _actionHandler = null;
    _handler = null;
  }

  /// Returns null when no foreground TDLib runtime is available. A false
  /// result means it was reachable but could not safely process this payload.
  Future<bool?> delegateToForeground(
    String payload,
    String deliveryId, {
    String? action,
    String? input,
  }) async {
    final target = IsolateNameServer.lookupPortByName(_portName);
    if (target == null) return null;
    final reply = ReceivePort();
    try {
      target.send({
        'payload': payload,
        'delivery_id': deliveryId,
        'reply': reply.sendPort,
        'action': ?action,
        'input': ?input,
      });
      final response = await reply.first.timeout(const Duration(seconds: 20));
      return response == true;
    } on TimeoutException {
      return false;
    } finally {
      reply.close();
    }
  }
}
