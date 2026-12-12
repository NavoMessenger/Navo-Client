/// Coalesces TDLib media download intents across player surfaces.
///
/// TDLib has one active download cursor per file.  Without this coordinator a
/// gallery, a fullscreen player and a seek request can repeatedly reposition
/// that cursor and starve each other.  Only the newest high-priority range is
/// allowed to run for a file; background completion is then resumed once it
/// finishes.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';

typedef MediaDownloadRequest =
    Future<Map<String, dynamic>?> Function(
      int fileId, {
      required int priority,
      required int offset,
      required int limit,
      required int accountSlot,
    });

class MediaDownloadCoordinator {
  MediaDownloadCoordinator._() : _download = _startDownload;

  @visibleForTesting
  MediaDownloadCoordinator.forTesting({required MediaDownloadRequest download})
    : _download = download;

  final MediaDownloadRequest _download;

  static Future<Map<String, dynamic>?> _startDownload(
    int fileId, {
    required int priority,
    required int offset,
    required int limit,
    required int accountSlot,
  }) => TdFileCenter.shared.startDownload(
    fileId,
    priority: priority,
    offset: offset,
    limit: limit,
    accountSlot: accountSlot,
  );
  static final shared = MediaDownloadCoordinator._();

  final Map<({int slot, int fileId}), _FileDownloadState> _states = {};

  /// The official download list owns the TDLib cursor for this file until its
  /// full transfer ends. Playback must not reposition it with downloadFile.
  void beginManagedDownload(int fileId, {required int accountSlot}) {
    _forFile(fileId, accountSlot).managedDownload = true;
  }

  void endManagedDownload(int fileId, {required int accountSlot}) {
    final state = _states[(slot: accountSlot, fileId: fileId)];
    if (state == null) return;
    state.managedDownload = false;
    state.resetWholeFileIntent();
    if (state.references == 0 && !state.busy) _removeIfCurrent(state);
  }

  Future<Map<String, dynamic>?> requestPlaybackPrefix(
    int fileId, {
    int bytes = 2 * 1024 * 1024,
    int? accountSlot,
  }) {
    return _forFile(fileId, accountSlot).requestRange(0, bytes, priority: 30);
  }

  /// A seek replaces an older seek rather than creating competing TDLib
  /// `downloadFile(offset:)` operations for the same sparse local file.
  Future<Map<String, dynamic>?> requestSeek(
    int fileId,
    int offset,
    int length, {
    int? accountSlot,
  }) {
    return _forFile(
      fileId,
      accountSlot,
    ).requestRange(offset, length, priority: 32);
  }

  /// Continues sequentially from a seek target without requesting a second
  /// competing range for the same sparse TDLib file.
  Future<Map<String, dynamic>?> continueFrom(
    int fileId,
    int offset, {
    int? accountSlot,
  }) {
    return _forFile(fileId, accountSlot).requestFrom(offset, priority: 32);
  }

  Future<Map<String, dynamic>?> continueToCompletion(
    int fileId, {
    required int total,
    int? accountSlot,
  }) {
    return _forFile(fileId, accountSlot).requestWhole();
  }

  void retain(int fileId, {int? accountSlot}) {
    _forFile(fileId, accountSlot).references++;
  }

  void release(int fileId, {int? accountSlot, bool cancelWhenUnused = false}) {
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    final key = (slot: slot, fileId: fileId);
    final state = _states[key];
    if (state == null) return;
    state.references = (state.references - 1).clamp(0, 1 << 30).toInt();
    if (state.references != 0) return;
    if (cancelWhenUnused && !state.managedDownload) {
      TdFileCenter.shared.cancelDownload(fileId, accountSlot: slot);
    }
    if (!state.busy && !state.managedDownload) _removeIfCurrent(state);
  }

  /// Invalidates all media download work owned by a removed account.
  void clearSlot(int slot) {
    final states = _states.entries
        .where((entry) => entry.key.slot == slot)
        .map((entry) => entry.value)
        .toList(growable: false);
    for (final state in states) {
      state.retire();
      _removeIfCurrent(state);
    }
  }

  _FileDownloadState _forFile(int fileId, int? accountSlot) {
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    final key = (slot: slot, fileId: fileId);
    return _states.putIfAbsent(key, () => _FileDownloadState(key, this));
  }

  void _removeIfCurrent(_FileDownloadState state) {
    if (identical(_states[state.key], state)) {
      _states.remove(state.key);
    }
  }
}

class _FileDownloadState {
  _FileDownloadState(this.key, this.owner);

  final ({int slot, int fileId}) key;
  final MediaDownloadCoordinator owner;
  int get fileId => key.fileId;
  int get slot => key.slot;
  int references = 0;
  Future<Map<String, dynamic>?>? _inFlight;
  int _generation = 0;
  bool _retired = false;
  bool _wholeFileRequested = false;
  bool managedDownload = false;
  bool get busy => _inFlight != null;

  void resetWholeFileIntent() => _wholeFileRequested = false;

  Future<Map<String, dynamic>?> requestRange(
    int offset,
    int length, {
    required int priority,
  }) {
    if (_retired || managedDownload || fileId <= 0 || length <= 0) {
      return Future<Map<String, dynamic>?>.value();
    }
    // A background completion request must not block metadata/seek demand.
    // Reset its intent so completion can resume after the critical range.
    _wholeFileRequested = false;
    final generation = ++_generation;
    return _runCritical(generation, () async {
      return owner._download(
        fileId,
        offset: offset,
        priority: priority,
        limit: length,
        accountSlot: slot,
      );
    });
  }

  Future<Map<String, dynamic>?> requestWhole() {
    if (managedDownload) return Future<Map<String, dynamic>?>.value();
    if (_wholeFileRequested) {
      return _inFlight ?? Future<Map<String, dynamic>?>.value();
    }
    _wholeFileRequested = true;
    final generation = ++_generation;
    return _enqueue(() async {
      if (_retired || generation != _generation) return null;
      final file = await owner._download(
        fileId,
        priority: 24,
        offset: 0,
        limit: 0,
        accountSlot: slot,
      );
      return _retired || generation != _generation ? null : file;
    });
  }

  Future<Map<String, dynamic>?> requestFrom(
    int offset, {
    required int priority,
  }) {
    if (_retired || managedDownload || fileId <= 0 || offset < 0) {
      return Future<Map<String, dynamic>?>.value();
    }
    // A background completion request must not block metadata/seek demand.
    // Reset its intent so completion can resume after the critical range.
    _wholeFileRequested = false;
    final generation = ++_generation;
    return _runCritical(generation, () async {
      return owner._download(
        fileId,
        priority: priority,
        offset: offset,
        limit: 0,
        accountSlot: slot,
      );
    });
  }

  Future<Map<String, dynamic>?> _runCritical(
    int generation,
    Future<Map<String, dynamic>?> Function() operation,
  ) {
    if (_retired || generation != _generation) {
      return Future<Map<String, dynamic>?>.value();
    }
    // TDLib has a single cursor per file. Foreground metadata and seek intents
    // must be issued now; waiting behind a background whole-file request makes
    // startup latency proportional to that earlier request.
    final operationFuture = operation()
        .then((value) {
          if (_retired || generation != _generation) return null;
          return value;
        })
        .catchError((_) => null);
    late final Future<Map<String, dynamic>?> tracked;
    tracked = operationFuture.whenComplete(() {
      if (identical(_inFlight, tracked)) {
        _inFlight = null;
        if (references == 0 || _retired) owner._removeIfCurrent(this);
      }
    });
    _inFlight = tracked;
    return tracked;
  }

  Future<Map<String, dynamic>?> _enqueue(
    Future<Map<String, dynamic>?> Function() operation,
  ) {
    if (_retired) return Future<Map<String, dynamic>?>.value();
    final previous = _inFlight;
    final operationFuture = (previous ?? Future<Map<String, dynamic>?>.value())
        .catchError((_) => null)
        .then((_) => operation());
    late final Future<Map<String, dynamic>?> tracked;
    tracked = operationFuture.whenComplete(() {
      if (identical(_inFlight, tracked)) {
        _inFlight = null;
        if (references == 0 || _retired) owner._removeIfCurrent(this);
      }
    });
    _inFlight = tracked;
    return tracked;
  }

  void retire() {
    if (_retired) return;
    _retired = true;
    references = 0;
    _generation++;
    TdFileCenter.shared.cancelDownload(fileId, accountSlot: slot);
  }
}
