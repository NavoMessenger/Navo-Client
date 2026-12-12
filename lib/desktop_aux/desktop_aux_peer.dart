import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';

abstract interface class DesktopAuxPeer {
  Future<T?> invokeMethod<T>(String method, [Object? arguments]);
  Future<void> setMethodCallHandler(
    Future<dynamic> Function(MethodCall)? handler,
  );
}

class DesktopAuxWindowMethodPeer implements DesktopAuxPeer {
  DesktopAuxWindowMethodPeer(this.channel);

  final WindowMethodChannel channel;

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) =>
      channel.invokeMethod<T>(method, arguments);

  @override
  Future<void> setMethodCallHandler(
    Future<dynamic> Function(MethodCall)? handler,
  ) => channel.setMethodCallHandler(handler);
}

/// A child engine can start before createWindow returns and the host installs
/// its peer. Retry only that registration gap; other channel errors are fatal.
Future<T?> invokeDesktopAuxStartup<T>(
  Future<T?> Function() invoke, {
  bool Function(T?)? accepted,
  int attempts = 40,
  Future<void> Function(Duration)? delay,
}) async {
  final wait = delay ?? Future<void>.delayed;
  for (var attempt = 0; attempt < attempts; attempt++) {
    try {
      final result = await invoke();
      if (accepted == null || accepted(result)) return result;
    } on WindowChannelException catch (error) {
      if (error.code != 'CHANNEL_UNREGISTERED' || attempt == attempts - 1) {
        rethrow;
      }
    }
    if (attempt < attempts - 1) {
      await wait(const Duration(milliseconds: 50));
    }
  }
  throw TimeoutException('Desktop auxiliary host did not acknowledge startup');
}

/// Serializes whole media transactions, including asynchronous release and
/// replacement. A failed operation must not poison the next user request.
class DesktopAuxOperationQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
