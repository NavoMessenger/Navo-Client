import 'frame_timing_metrics.dart';

/// Only fixed categories may cross the diagnostics boundary.
enum NavigationPageCategory { chat, profile, settings, media, other }

enum NavigationMotion { enter, back, gesture }

enum NavigationOutcome { completed, cancelled, removed }

class _NavigationSpan {
  _NavigationSpan(this.id, this.category, this.motion, this.start);
  final int id, start;
  final NavigationPageCategory category;
  final NavigationMotion motion;
  final frames = FrameTimingMetrics(capacity: 240);
  final settling = FrameTimingMetrics(capacity: 240);
  int? end, firstFrame;
  NavigationOutcome outcome = NavigationOutcome.completed;
}

/// Attributes delayed FrameTiming batches without retaining a Route or content.
/// Timestamps use the same monotonic clock as FrameTiming and Timeline.
class NavigationFrameTrace {
  NavigationFrameTrace({this.capacity = 64}) : assert(capacity > 0);
  final int capacity;
  static const settleMicros = 100000;
  static const deliveryGraceMicros = 1000000;
  final _spans = <Object, _NavigationSpan>{};
  int _nextId = 0;

  Object begin(
    NavigationPageCategory category,
    NavigationMotion motion,
    int at,
  ) {
    while (_spans.length >= capacity) {
      _spans.remove(_spans.keys.first);
    }
    final token = Object();
    _spans[token] = _NavigationSpan(++_nextId, category, motion, at);
    return token;
  }

  void end(Object? token, int at, NavigationOutcome outcome) {
    final span = _spans[token];
    if (span == null || span.end != null) return;
    span.end = at;
    span.outcome = outcome;
  }

  void record({
    required int vsync,
    required int finish,
    required int buildMicros,
    required int rasterMicros,
  }) {
    for (final span in _spans.values) {
      if (finish < span.start) continue;
      final end = span.end;
      if (end == null || vsync <= end) {
        span.firstFrame = span.firstFrame == null || vsync < span.firstFrame!
            ? vsync
            : span.firstFrame;
        span.frames.record(
          buildMicros: buildMicros,
          rasterMicros: rasterMicros,
        );
      } else if (vsync <= end + settleMicros) {
        span.settling.record(
          buildMicros: buildMicros,
          rasterMicros: rasterMicros,
        );
      }
    }
  }

  List<Map<String, Object>> drain({
    required int now,
    required double refreshRate,
  }) {
    final ready = _spans.entries
        .where(
          (entry) =>
              entry.value.end != null &&
              now >= entry.value.end! + settleMicros + deliveryGraceMicros,
        )
        .toList();
    return [
      for (final entry in ready)
        _report(_spans.remove(entry.key)!, refreshRate),
    ];
  }

  Map<String, Object> _report(_NavigationSpan span, double refreshRate) => {
    'sequence': span.id,
    'category': span.category.name,
    'motion': span.motion.name,
    'outcome': span.outcome.name,
    'animation_ms': (span.end! - span.start) / 1000,
    if (span.firstFrame != null)
      'first_frame_delay_ms': ((span.firstFrame! - span.start) / 1000).clamp(
        0,
        double.infinity,
      ),
    ...span.frames.drain(refreshRate: refreshRate),
    for (final entry in span.settling.drain(refreshRate: refreshRate).entries)
      'settle_${entry.key}': entry.value,
  };

  bool get hasFinished => _spans.values.any((span) => span.end != null);
  void clear() => _spans.clear();
}
