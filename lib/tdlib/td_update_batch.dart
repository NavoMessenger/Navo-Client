import 'dart:convert';

import 'compact_chat_metadata.dart';

/// Bounded batch assembled by the TDLib receive isolate.
///
/// Message/chat/response ordering is retained exactly. Only repeated
/// `updateFile` entries for the same file are replaceable within one batch.
class TdUpdateBatchBuilder {
  static const maxRawEvents = 256;
  static const maxEstimatedBytes = 1024 * 1024;
  static const maxLatency = Duration(milliseconds: 8);

  final List<Object?> _items = <Object?>[];
  final Map<(int?, int), int> _lastFileUpdateIndex = <(int?, int), int>{};
  final Map<(int?, int), (bool, bool)> _lastFileUpdateState =
      <(int?, int), (bool, bool)>{};
  int _rawEventCount = 0;
  int _estimatedBytes = 0;

  int get rawEventCount => _rawEventCount;
  int get estimatedBytes => _estimatedBytes;

  bool isFull(Duration elapsed) =>
      _rawEventCount >= maxRawEvents ||
      _estimatedBytes >= maxEstimatedBytes ||
      elapsed >= maxLatency;

  void addRaw(String raw) {
    _rawEventCount++;
    _estimatedBytes += raw.length * 2;
    Object value = raw;
    try {
      final object = jsonDecode(raw);
      if (object is Map<String, dynamic>) {
        compactChatMetadata(object);
        value = object;
      }
    } catch (_) {
      // Preserve malformed input for the main isolate's existing safety path.
    }

    if (value is Map<String, dynamic> && value['@type'] == 'updateFile') {
      final file = value['file'];
      final fileId = file is Map ? file['id'] : null;
      if (fileId is int) {
        final rawClientId = value['@client_id'];
        final clientId = rawClientId is num ? rawClientId.toInt() : null;
        final key = (clientId, fileId);
        final local = file['local'];
        final active = local is Map && local['is_downloading_active'] == true;
        final completed =
            local is Map && local['is_downloading_completed'] == true;
        final state = (active, completed);
        final previous = _lastFileUpdateIndex[key];
        // Progress within the same state is replaceable. Preserve state edges
        // (idle -> active, active -> terminal, incomplete -> completed), since
        // file waiters use those transitions to decide success vs failure.
        if (previous != null && _lastFileUpdateState[key] == state) {
          _items[previous] = null;
        }
        _lastFileUpdateIndex[key] = _items.length;
        _lastFileUpdateState[key] = state;
      }
    }
    _items.add(value);
  }

  List<Object> take() => _items.whereType<Object>().toList(growable: false);
}
