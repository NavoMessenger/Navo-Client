//
//  transcript_extent_cache.dart
//
//  Measured row heights for chat transcript jumps. Mirrors official Telegram
//  Android scrollToPositionWithOffset: sum known extents to an entry index
//  instead of guessing absolute pixels for the whole list.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Stable heights keyed by transcript entry [Key] (ValueKey / etc.).
class TranscriptExtentCache {
  final Map<Object, double> _heights = {};
  List<Object> _order = const [];
  VoidCallback? onChanged;
  Timer? _notifyTimer;

  Map<Object, double> get heights => Map.unmodifiable(_heights);

  void dispose() {
    _notifyTimer?.cancel();
    onChanged = null;
  }

  /// Current visual order of entry keys (same as ListView item order).
  void setOrder(List<Object> keys) {
    _order = List<Object>.from(keys);
    final live = keys.toSet();
    _heights.removeWhere((key, _) => !live.contains(key));
  }

  void report(Object key, double height) {
    if (height <= 0) return;
    final prev = _heights[key];
    if (prev != null && (prev - height).abs() < 0.5) return;
    _heights[key] = height;
    _scheduleNotify();
  }

  void clear() {
    if (_heights.isEmpty) return;
    _heights.clear();
    _scheduleNotify();
  }

  bool hasMeasured(Object key) => _heights.containsKey(key);

  double heightOf(Object key, double Function() fallback) {
    return _heights[key] ?? fallback();
  }

  /// Pixels from list content top (including [paddingTop]) to the top of [index].
  double offsetBefore(
    int index, {
    required double paddingTop,
    required double Function(int i) fallbackHeight,
  }) {
    var before = paddingTop;
    final n = math.min(index, _order.length);
    for (var i = 0; i < n; i++) {
      final key = _order[i];
      before += heightOf(key, () => fallbackHeight(i));
    }
    return before;
  }

  /// Scroll offset so entry [index] top lands at [alignment] × viewport.
  double? scrollOffsetForIndex(
    int index, {
    required double paddingTop,
    required double alignment,
    required double viewport,
    required double maxScrollExtent,
    required double Function(int i) fallbackHeight,
  }) {
    if (index < 0 || index >= _order.length) return null;
    final before = offsetBefore(
      index,
      paddingTop: paddingTop,
      fallbackHeight: fallbackHeight,
    );
    final raw = before - viewport * alignment;
    return raw.clamp(0.0, math.max(0.0, maxScrollExtent));
  }

  /// Scroll offset so entry [index] top lands at absolute [desiredTop] in the
  /// viewport (official scrollToPositionWithOffset / center-band landing).
  double? scrollOffsetForDesiredTop(
    int index, {
    required double paddingTop,
    required double desiredTop,
    required double maxScrollExtent,
    required double Function(int i) fallbackHeight,
  }) {
    if (index < 0 || index >= _order.length) return null;
    final before = offsetBefore(
      index,
      paddingTop: paddingTop,
      fallbackHeight: fallbackHeight,
    );
    return (before - desiredTop).clamp(0.0, math.max(0.0, maxScrollExtent));
  }

  /// Best-effort visible entry index from current [scrollPixels].
  int approxIndexAtPixels(
    double scrollPixels, {
    required double paddingTop,
    required double Function(int i) fallbackHeight,
  }) {
    if (_order.isEmpty) return 0;
    var acc = paddingTop;
    for (var i = 0; i < _order.length; i++) {
      final h = heightOf(_order[i], () => fallbackHeight(i));
      if (acc + h > scrollPixels) return i;
      acc += h;
    }
    return _order.length - 1;
  }

  void _scheduleNotify() {
    _notifyTimer?.cancel();
    _notifyTimer = Timer(const Duration(milliseconds: 32), () {
      onChanged?.call();
    });
  }
}

/// Official Telegram Android [ChatActivity.getScrollOffsetForMessage(height)]:
/// center the message top in the content band below [topInset] / above
/// [bottomInset]. Returns the y offset from the content-band top.
double officialJumpYOffset({
  required double viewport,
  required double topInset,
  required double bottomInset,
  required double messageHeight,
}) {
  final available = viewport - topInset - bottomInset;
  return math.max(-2.0, (available - messageHeight) / 2);
}

/// Absolute viewport Y where the message top should land.
double officialJumpDesiredTop({
  required double viewport,
  required double topInset,
  required double bottomInset,
  required double messageHeight,
}) {
  return topInset +
      officialJumpYOffset(
        viewport: viewport,
        topInset: topInset,
        bottomInset: bottomInset,
        messageHeight: messageHeight,
      );
}
