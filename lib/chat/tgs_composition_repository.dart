import 'dart:async';
import 'dart:collection';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:lottie/lottie.dart';

import 'tgs_decode_pool.dart';

/// Process-wide pure-Dart TGS loader and composition cache.
///
/// gzip work stays on the fixed isolate pool. Parsed compositions are
/// single-flighted by logical Telegram file key and retained only within a
/// small LRU; callers own explicit leases so memory-pressure cleanup never
/// invalidates a composition that is currently painting.
class TgsCompositionRepository {
  TgsCompositionRepository._();

  static final shared = TgsCompositionRepository._();
  static const inactiveGrace = Duration(seconds: 5);

  final LinkedHashMap<String, _TgsCompositionEntry> _entries =
      LinkedHashMap<String, _TgsCompositionEntry>();
  final _queued = <_TgsCompositionEntry, String>{};
  int _loading = 0;
  int _cancelled = 0;
  int _activeLeases = 0;
  int _loads = 0;
  int _failures = 0;

  int get _entryLimit =>
      defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS
      ? 16
      : 32;

  Future<TgsCompositionLease?> acquire({
    required String key,
    required String path,
    // Null from the callback withdraws this consumer. Smaller values take
    // priority. Other consumers of the same composition keep their request.
    double? Function()? loadPriority,
  }) async {
    var entry = _entries.remove(key);
    if (entry == null || entry.path != path) {
      entry = _TgsCompositionEntry(path);
      if (!kReleaseMode) {
        final trace = developer.TimelineTask()..start('Media.tgsComposition');
        unawaited(
          entry.result.future.then<void>((composition) {
            trace.finish(arguments: {'ready': composition != null});
          }),
        );
      }
      _queued[entry] = key;
      // Coalesce requests from one frame before choosing the closest source.
      scheduleMicrotask(_pump);
    }
    _entries[key] = entry;
    entry.releaseTimer?.cancel();
    entry.releaseTimer = null;
    entry.references++;
    _activeLeases++;
    final demand = loadPriority ?? _unconditionalPriority;
    final request = Object();
    entry.demands[request] = demand;
    final composition = await entry.result.future;
    entry.demands.remove(request);
    if (composition == null ||
        !identical(_entries[key], entry) ||
        demand() == null) {
      _releaseEntry(key, entry);
      return null;
    }
    _evictInactive();
    return TgsCompositionLease._(this, key, entry, composition);
  }

  static double _unconditionalPriority() => 0;

  double? _priority(String key, _TgsCompositionEntry entry) {
    if (!identical(_entries[key], entry)) return null;
    double? best;
    for (final demand in entry.demands.values) {
      final value = demand();
      if (value != null && (best == null || value < best)) best = value;
    }
    return best;
  }

  void _pump() {
    while (_loading < TgsDecodePool.shared.capacity && _queued.isNotEmpty) {
      _TgsCompositionEntry? next;
      double? best;
      for (final item in _queued.entries.toList(growable: false)) {
        final priority = _priority(item.value, item.key);
        if (priority == null) {
          _queued.remove(item.key);
          _cancelled++;
          if (identical(_entries[item.value], item.key)) {
            _entries.remove(item.value);
          }
          item.key.result.complete(null);
        } else if (best == null || priority < best) {
          best = priority;
          next = item.key;
        }
      }
      if (next == null) return;
      final key = _queued.remove(next)!;
      _loading++;
      unawaited(_load(key, next));
    }
  }

  Future<void> _load(String key, _TgsCompositionEntry entry) async {
    _loads++;
    LottieComposition? composition;
    try {
      final bytes = await TgsDecodePool.shared.decodePath(entry.path);
      if (_priority(key, entry) == null) {
        _cancelled++;
        return;
      }
      if (bytes != null) composition = await LottieComposition.fromBytes(bytes);
      if (composition == null) _failures++;
    } catch (_) {
      _failures++;
    } finally {
      if (composition == null && identical(_entries[key], entry)) {
        _entries.remove(key);
      }
      entry.result.complete(composition);
      _loading--;
      _pump();
    }
  }

  void _release(TgsCompositionLease lease) {
    if (lease._released) return;
    lease._released = true;
    _releaseEntry(lease.key, lease._entry);
    _evictInactive();
  }

  void _releaseEntry(String key, _TgsCompositionEntry entry) {
    if (entry.references > 0) entry.references--;
    if (_activeLeases > 0) _activeLeases--;
    if (entry.references == 0 && identical(_entries[key], entry)) {
      entry.releaseTimer?.cancel();
      entry.releaseTimer = Timer(inactiveGrace, () {
        entry.releaseTimer = null;
        if (entry.references == 0 && identical(_entries[key], entry)) {
          _entries.remove(key);
        }
      });
    }
  }

  void _evictInactive() {
    if (_entries.length <= _entryLimit) return;
    for (final key in _entries.keys.toList()) {
      if (_entries.length <= _entryLimit) break;
      if (_entries[key]?.references == 0) {
        _entries.remove(key)?.releaseTimer?.cancel();
      }
    }
  }

  void clearInactive() {
    _entries.removeWhere((_, entry) {
      if (entry.references != 0) return false;
      entry.releaseTimer?.cancel();
      return true;
    });
  }

  void clearAll() {
    for (final entry in _entries.values) {
      entry.releaseTimer?.cancel();
    }
    _entries.clear();
    for (final entry in _queued.keys) {
      entry.result.complete(null);
      _cancelled++;
    }
    _queued.clear();
  }

  Map<String, int> get debugSnapshot => {
    'entries': _entries.length,
    'activeLeases': _activeLeases,
    'pending': _entries.values
        .where((entry) => !entry.result.isCompleted)
        .length,
    'loads': _loads,
    'queued': _queued.length,
    'loading': _loading,
    'cancelled': _cancelled,
    'failures': _failures,
  };
}

class _TgsCompositionEntry {
  _TgsCompositionEntry(this.path);

  final String path;
  final result = Completer<LottieComposition?>();
  final demands = <Object, double? Function()>{};
  int references = 0;
  Timer? releaseTimer;
}

class TgsCompositionLease {
  TgsCompositionLease._(
    this._repository,
    this.key,
    this._entry,
    this.composition,
  );

  final TgsCompositionRepository _repository;
  final String key;
  final _TgsCompositionEntry _entry;
  final LottieComposition composition;
  bool _released = false;

  bool get released => _released;
  void release() => _repository._release(this);
}
