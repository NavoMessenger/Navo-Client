import 'dart:async';

import 'package:flutter/foundation.dart';

/// Priority used by the process-wide resource runtime. Higher priorities are
/// never reclaimed by a lower-priority background cleanup.
enum ResourcePriority { background, page, visible, userInitiated }

enum ResourceState { requested, active, suspended, releasing, released }

/// Immutable owner identity shared by routes, chats and media resources.
@immutable
class ResourceOwner {
  const ResourceOwner({
    required this.id,
    this.accountSlot,
    this.chatId,
    this.generation = 0,
  });

  final String id;
  final int? accountSlot;
  final int? chatId;
  final int generation;

  @override
  bool operator ==(Object other) =>
      other is ResourceOwner &&
      other.id == id &&
      other.accountSlot == accountSlot &&
      other.chatId == chatId &&
      other.generation == generation;

  @override
  int get hashCode => Object.hash(id, accountSlot, chatId, generation);
}

typedef ResourceRelease = FutureOr<void> Function();

/// Lightweight process-wide registry for reconstructible resources.
///
/// The registry intentionally does not own media/player implementations. It
/// only owns lifecycle and generation guarantees, so existing coordinators can
/// migrate incrementally without changing playback behaviour.
class ResourceRuntime extends ChangeNotifier {
  ResourceRuntime._();

  static final shared = ResourceRuntime._();

  final Map<String, _ResourceEntry> _entries = <String, _ResourceEntry>{};
  final Set<_ResourceEntry> _retiring = {};
  // A releasing entry can still occupy its key, or a successor may have
  // replaced it. Count each generation exactly once without copying the registry.
  Iterable<_ResourceEntry> get _allEntries sync* {
    for (final entry in _entries.values) {
      if (entry.state != ResourceState.releasing) yield entry;
    }
    yield* _retiring;
  }

  int _generation = 0;

  int get generation => _generation;
  int get activeCount => _allEntries
      .where((entry) => entry.state != ResourceState.released)
      .length;

  Map<String, int> get debugSnapshot {
    var active = 0;
    var requested = 0;
    var suspended = 0;
    var releasing = 0;
    var bytes = 0;
    for (final entry in _allEntries) {
      bytes += entry.estimatedBytes;
      if (entry.state != ResourceState.released) active++;
      if (entry.state == ResourceState.requested) requested++;
      if (entry.state == ResourceState.suspended) suspended++;
      if (entry.state == ResourceState.releasing) releasing++;
    }
    return {
      'entries': _entries.length,
      'active': active,
      'requested': requested,
      'suspended': suspended,
      'releasing': releasing,
      'generation': _generation,
      'owners': _entries.values.map((entry) => entry.owner).toSet().length,
      'estimatedBytes': bytes,
    };
  }

  ResourceLease register({
    required ResourceOwner owner,
    required String key,
    required ResourcePriority priority,
    int estimatedBytes = 0,
    ResourceRelease? onRelease,
  }) {
    final entryKey = '${owner.id}:$key';
    final existing = _entries[entryKey];
    if (existing != null &&
        existing.state != ResourceState.released &&
        existing.state != ResourceState.releasing) {
      existing.references++;
      return ResourceLease._(this, entryKey, existing.generation);
    }
    final entry = _ResourceEntry(
      owner: owner,
      priority: priority,
      estimatedBytes: estimatedBytes,
      onRelease: onRelease,
      generation: ++_generation,
    );
    _entries[entryKey] = entry;
    notifyListeners();
    return ResourceLease._(this, entryKey, entry.generation);
  }

  bool isCurrent(ResourceLease lease) {
    final entry = _entries[lease.key];
    return entry != null &&
        entry.generation == lease.generation &&
        entry.state != ResourceState.released &&
        entry.state != ResourceState.releasing;
  }

  void markActive(ResourceLease lease) {
    final entry = _entries[lease.key];
    if (entry == null ||
        entry.generation != lease.generation ||
        entry.state == ResourceState.releasing)
      return;
    entry.state = ResourceState.active;
    notifyListeners();
  }

  void suspendOwner(String ownerId) {
    for (final entry in _entries.values) {
      if (entry.owner.id == ownerId && entry.state == ResourceState.active) {
        entry.state = ResourceState.suspended;
      }
    }
    notifyListeners();
  }

  Future<void> releaseOwner(String ownerId) async {
    final entries = [
      for (final item in _entries.entries)
        if (item.value.owner.id == ownerId) item,
    ];
    for (final entry in entries) {
      await _releaseEntry(entry.key, entry.value);
    }
    await Future.wait(
      _retiring
          .where((entry) => entry.owner.id == ownerId)
          .map((entry) => entry.releaseFuture!)
          .toList(),
    );
    notifyListeners();
  }

  Future<void> releaseBelow(ResourcePriority priority) async {
    final entries = [
      for (final item in _entries.entries)
        if (item.value.priority.index < priority.index) item,
    ];
    for (final entry in entries) {
      await _releaseEntry(entry.key, entry.value);
    }
    await Future.wait(
      _retiring
          .where((entry) => entry.priority.index < priority.index)
          .map((entry) => entry.releaseFuture!)
          .toList(),
    );
    notifyListeners();
  }

  Future<void> releaseAll() async {
    _generation++;
    for (final entry in _entries.entries.toList()) {
      await _releaseEntry(entry.key, entry.value);
    }
    await Future.wait(_retiring.map((entry) => entry.releaseFuture!).toList());
    notifyListeners();
  }

  Future<void> _releaseEntry(String key, _ResourceEntry entry) {
    if (entry.releaseFuture != null) return entry.releaseFuture!;
    entry.state = ResourceState.releasing;
    _retiring.add(entry);
    // Publish the barrier before invoking the callback: disposers may release
    // their own lease synchronously. A retired entry cannot delete its successor.
    final done = Completer<void>();
    entry.releaseFuture = done.future;
    Future<void>.sync(() async => await entry.onRelease?.call()).then(
      (_) {
        entry.state = ResourceState.released;
        _retiring.remove(entry);
        if (identical(_entries[key], entry)) _entries.remove(key);
        done.complete();
        notifyListeners();
      },
      onError: (Object error, StackTrace stack) {
        // Keep failed native teardown accounted, rather than pretending the
        // associated memory has been returned.
        done.completeError(error, stack);
        notifyListeners();
      },
    );
    return done.future;
  }

  Future<void> _releaseLease(ResourceLease lease) async {
    final entry = _entries[lease.key];
    if (entry == null || entry.generation != lease.generation) return;
    if (entry.references > 1) {
      entry.references--;
      notifyListeners();
      return;
    }
    await _releaseEntry(lease.key, entry);
    notifyListeners();
  }
}

class ResourceLease {
  ResourceLease._(this._runtime, this.key, this.generation);

  final ResourceRuntime _runtime;
  final String key;
  final int generation;
  bool _released = false;

  bool get isCurrent => !_released && _runtime.isCurrent(this);

  void markActive() => _runtime.markActive(this);
  void update({int? estimatedBytes, ResourcePriority? priority}) {
    if (!isCurrent) return;
    final entry = _runtime._entries[key]!;
    if (estimatedBytes != null)
      entry.estimatedBytes = estimatedBytes.clamp(0, 1 << 62);
    if (priority != null) entry.priority = priority;
  }

  void release() {
    if (_released) return;
    _released = true;
    unawaited(_runtime._releaseLease(this));
  }
}

class _ResourceEntry {
  _ResourceEntry({
    required this.owner,
    required this.priority,
    required this.estimatedBytes,
    required this.onRelease,
    required this.generation,
  });

  final ResourceOwner owner;
  ResourcePriority priority;
  int estimatedBytes;
  final ResourceRelease? onRelease;
  final int generation;
  ResourceState state = ResourceState.requested;
  int references = 1;
  Future<void>? releaseFuture;
}
