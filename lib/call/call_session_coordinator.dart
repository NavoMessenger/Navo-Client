import 'dart:async';
import 'package:flutter/foundation.dart';

/// One media owner across direct calls and video chats. Release is a barrier,
/// not an optimistic UI state change.
class CallSessionCoordinator extends ChangeNotifier {
  static final shared = CallSessionCoordinator();
  Future<bool> Function()? confirmStop;
  Future<bool> requestStop() async =>
      !occupied || (await confirmStop?.call() ?? false);
  final Map<Object, Future<void> Function()> _interruptions = {};
  void registerInterruption(Object owner, Future<void> Function() pause) =>
      _interruptions[owner] = pause;
  void unregisterInterruption(Object owner) => _interruptions.remove(owner);
  Future<void> prepareMedia() async {
    for (final pause in List.of(_interruptions.values)) {
      await pause();
    }
  }

  Object? _owner;
  Future<void> Function()? _stop;
  Future<void>? _stopping;
  bool get occupied => _owner != null;
  bool owns(Object owner) => identical(_owner, owner);
  bool claim(Object owner, Future<void> Function() stop) {
    if (_stopping != null || (_owner != null && !owns(owner))) return false;
    _owner = owner;
    _stop = stop;
    notifyListeners();
    return true;
  }

  void release(Object owner) {
    if (!owns(owner)) return;
    _owner = null;
    _stop = null;
    notifyListeners();
  }

  Future<void> stopCurrent() {
    final pending = _stopping;
    if (pending != null) return pending;
    final stop = _stop;
    if (stop == null) return Future.value();
    final owner = _owner;
    late final Future<void> task;
    task = Future<void>.sync(stop)
        .then((_) {
          if (identical(owner, _owner)) release(owner!);
        })
        .whenComplete(() {
          if (identical(_stopping, task)) _stopping = null;
        });
    _stopping = task;
    return task;
  }
}
