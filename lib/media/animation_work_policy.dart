import 'dart:typed_data';

/// Publication identity includes the decoder's prepare epoch. Sequences from
/// different workers/media preparations are not comparable.
class FramePublicationGate {
  Object? _context;
  int? _sequence;
  int? _width, _height;

  /// Only a successfully displayed frame may suppress native readback.
  int sequenceFor(Object context) =>
      identical(context, _context) ? _sequence ?? 0 : 0;

  bool shouldPublish({
    required Object context,
    required int sequence,
    required int width,
    required int height,
  }) =>
      width > 0 &&
      height > 0 &&
      (!identical(context, _context) ||
          _sequence == null ||
          sequence > _sequence! ||
          width != _width ||
          height != _height);

  void published({
    required Object context,
    required int sequence,
    required int width,
    required int height,
  }) {
    _context = context;
    _sequence = sequence;
    _width = width;
    _height = height;
  }

  void clear() {
    _context = null;
    _sequence = null;
    _width = _height = null;
  }
}

/// Earliest eligible source deadline. Busy/hidden/failed sources are omitted
/// by the owner; when none remain, completion/visibility events own wakeup.
Duration? nextAnimationWake(DateTime now, Iterable<DateTime> deadlines) {
  DateTime? next;
  for (final deadline in deadlines) {
    if (next == null || deadline.isBefore(next)) next = deadline;
  }
  if (next == null) return null;
  final delay = next.difference(now);
  return delay.isNegative ? Duration.zero : delay;
}

/// Injectable boundary for deterministic scheduling tests; no native player
/// or texture is created by a fake decoder.
class AnimationDecodeRequest {
  const AnimationDecodeRequest({
    required this.workerId,
    required this.path,
    required this.width,
    required this.height,
    required this.positionMs,
  });
  final int workerId;
  final String path;
  final int width, height, positionMs;
}

class AnimationDecodedFrame {
  const AnimationDecodedFrame({
    required this.bytes,
    required this.width,
    required this.height,
    required this.durationMs,
    required this.context,
    required this.sequence,
    this.frameAdvanced = true,
    this.unchanged = false,
    this.rotationDegrees = 0,
    this.pixelAspectRatio = 1,
  });
  final Uint8List bytes;
  final int width, height, durationMs, sequence;
  final Object context;
  final bool frameAdvanced;
  final bool unchanged;
  // Raw decoder pixels do not include the container's display transform.
  final int rotationDegrees;
  final double pixelAspectRatio;
}

/// Stable diagnostic categories; never embed decoder messages or media paths.
enum AnimationDecodeFailure {
  prepare,
  readTimeout,
  invalidFrame,
  operationTimeout,
  image,
  unavailable,
  other,
}

class AnimationDecodeException implements Exception {
  const AnimationDecodeException(this.reason, {this.nativeCode, this.nearEnd});
  final AnimationDecodeFailure reason;
  final int? nativeCode;
  final bool? nearEnd;
  @override
  String toString() => 'AnimationDecodeException(${reason.name})';
}

/// Select by deadline/first-frame priority first, then preserve decoder
/// affinity inside that selection. Reuse must never displace an overdue source.
List<(W, S)> assignAnimationWorkers<W, S>({
  required List<W> workers,
  required List<S> dueSources,
  required bool Function(W, S) canReuse,
}) {
  final selected = dueSources.take(workers.length).toList();
  final idle = workers.toList();
  final assignments = <(W, S)>[];
  for (final worker in workers) {
    final index = selected.indexWhere((source) => canReuse(worker, source));
    if (index < 0) continue;
    assignments.add((worker, selected.removeAt(index)));
    idle.remove(worker);
  }
  for (var i = 0; i < selected.length; i++) {
    assignments.add((idle[i], selected[i]));
  }
  return assignments;
}

/// Playback completion uses the logical duration, but the decoder must seek
/// inside the stream. The exact end timestamp may have no decodable frame.
int animationDecodePositionMs(int logicalPositionMs, int durationMs) {
  final position = logicalPositionMs < 0 ? 0 : logicalPositionMs;
  if (durationMs <= 0) return position;
  return position.clamp(0, durationMs - 1);
}

/// An EOS during accurate prepare can occur in the trailing presentation
/// interval. Retry once from its earlier edge; do not shorten logical playback
/// or apply this to an interior/unknown-duration decoder failure.
int? animationTailRetryPositionMs({
  required int nativeCode,
  required int positionMs,
  required int durationMs,
  required double frameRate,
}) {
  if (nativeCode != -8 ||
      positionMs <= 0 ||
      durationMs <= 0 ||
      !frameRate.isFinite ||
      frameRate <= 0)
    return null;
  final interval = 1000 / frameRate;
  if (positionMs <= durationMs - interval) return null;
  final retry = durationMs - interval.ceil();
  return retry.clamp(0, positionMs - 1);
}
