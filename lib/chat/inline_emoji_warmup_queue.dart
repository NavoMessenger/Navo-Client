/// Bounds concurrent composition warmups for inline emoji.
///
/// A channel post can contain hundreds of different TGS files. Starting all
/// of them in one frame duplicates decoded JSON and Dart Lottie models. This
/// is a preparation limit, not a playback quota: visible glyphs still play,
/// while rows scrolled away before their turn allocate nothing.
library;

import '../app/thermal_work_metrics.dart';
import 'dart:async';
import 'package:flutter/widgets.dart';

import '../app/visual_activity.dart';

class InlineEmojiWarmupTicket {
  InlineEmojiWarmupTicket._(this._queue, this._id);

  final InlineEmojiWarmupQueue _queue;
  final int _id;
  bool _cancelled = false;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _queue._cancel(_id);
  }
}

class InlineEmojiWarmupQueue with WidgetsBindingObserver {
  InlineEmojiWarmupQueue._();
  static final shared = InlineEmojiWarmupQueue._();

  static const _maxConcurrent = 2;
  final Map<int, ({Future<void> Function() callback, WorkDemand demand})>
  _pending = {};
  bool _observing = false;
  bool _scheduled = false;
  int _active = 0;
  int _nextId = 1;

  InlineEmojiWarmupTicket enqueue(
    Future<void> Function() callback, {
    WorkDemand demand = WorkDemand.visibleContent,
  }) {
    final id = _nextId++;
    _pending[id] = (callback: callback, demand: demand);
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    _resume();
    return InlineEmojiWarmupTicket._(this, id);
  }

  void _resume() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (_pending.isNotEmpty &&
        _active < _maxConcurrent &&
        !_scheduled &&
        isVisualForegroundLifecycle(state)) {
      _scheduled = true;
      scheduleMicrotask(() {
        _scheduled = false;
        while (_pending.isNotEmpty &&
            _active < _maxConcurrent &&
            isVisualForegroundLifecycle(
              WidgetsBinding.instance.lifecycleState,
            )) {
          _drainOne();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (isVisualForegroundLifecycle(state)) _resume();
  }

  void _stop() {
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _observing = false;
  }

  int get pendingCount => _pending.length;

  void _cancel(int id) {
    if (_pending.containsKey(id))
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.warmupCancelled);
    _pending.remove(id);
    if (_pending.isEmpty) {
      _stop();
    }
  }

  void _drainOne() {
    if (_pending.isEmpty) {
      _stop();
      return;
    }
    var entry = _pending.entries.first;
    for (final candidate in _pending.entries) {
      if (candidate.value.demand.index < entry.value.demand.index)
        entry = candidate;
    }
    _pending.remove(entry.key);
    if (_pending.isEmpty) _stop();
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.warmupStarts);
    _active++;
    unawaited(
      Future<void>.sync(entry.value.callback).whenComplete(() {
        _active--;
        _resume();
      }),
    );
  }

  void clear() {
    _pending.clear();
    _stop();
  }
}
