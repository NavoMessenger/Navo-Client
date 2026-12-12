import 'dart:async';

/// A close intent fences reuse before native fullscreen/hide and decoder drain.
/// Completion retains the intent so a pending open can distinguish a user
/// cancellation from a genuine startup failure. A cancelled close releases it.
class DesktopAuxCloseTransaction {
  Completer<void>? _pending;
  bool _requested = false;
  bool _retiring = false;
  bool get requested => _requested;

  Future<void> begin() {
    _requested = true;
    return (_pending ??= Completer<void>()).future;
  }

  void complete() {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  void retire() {
    begin();
    _retiring = true;
  }

  void cancel() {
    // A lost peer response must not release reuse while native destruction
    // has already started in the host.
    if (_retiring) return;
    _requested = false;
    complete();
  }
}

Future<void> runDesktopAuxCloseTransaction({
  required Future<bool> Function() begin,
  required Future<void> Function() close,
  required Future<void> Function() cancel,
}) async {
  if (!await begin()) return;
  try {
    await close();
  } catch (error, stack) {
    try {
      await cancel();
    } catch (_) {
      // Preserve the teardown error; the host's bounded barrier can recover
      // even if the child can no longer send the cancellation acknowledgement.
    }
    Error.throwWithStackTrace(error, stack);
  }
}
