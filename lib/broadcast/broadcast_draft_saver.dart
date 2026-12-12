import 'dart:async';

/// Debounces only editable draft writes. Durable sending intents and outcomes
/// are never delayed by this presentation helper.
class BroadcastDraftSaver {
  BroadcastDraftSaver(
    this.save, {
    this.delay = const Duration(milliseconds: 300),
  });
  final void Function() save;
  final Duration delay;
  Timer? _timer;
  bool _dirty = false, _closed = false;
  void schedule() {
    if (_closed) return;
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_closed || !_dirty) return;
    _dirty = false;
    save();
  }

  void close() {
    flush();
    _closed = true;
    _timer?.cancel();
  }
}
