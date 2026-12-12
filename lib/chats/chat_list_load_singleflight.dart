import 'package:flutter/foundation.dart';

/// Process-wide singleflight for TDLib chat-list load requests.
///
/// Several screens own independent list projections, but TDLib loading is an
/// account/list operation. Sharing the request prevents those screens from
/// issuing duplicate `loadChats` calls while every consumer still receives
/// the same success/404/error result and maintains its own projection.
class ChatListLoadSingleflight {
  ChatListLoadSingleflight._();

  static final Map<(int, String), Future<Object?>> _inFlight = {};

  static Future<T> run<T>({
    required int slot,
    required String listKey,
    required Future<T> Function() load,
  }) {
    final key = (slot, listKey);
    final existing = _inFlight[key];
    if (existing != null) return existing.then((value) => value as T);

    late final Future<T> tracked;
    tracked = Future<T>.sync(load).whenComplete(() {
      if (identical(_inFlight[key], tracked)) _inFlight.remove(key);
    });
    _inFlight[key] = tracked;
    return tracked;
  }

  @visibleForTesting
  static int get inFlightCount => _inFlight.length;

  @visibleForTesting
  static void resetForTesting() => _inFlight.clear();
}
