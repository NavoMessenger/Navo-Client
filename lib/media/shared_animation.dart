import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

enum SharedAnimationFormat { tgs, gif, mpeg4, webm }

enum SharedAnimationMode { loop, oncePerVisibility, static }

enum SharedAnimationQuality { full, fps15, fps8, fps4, paused }

@immutable
class SharedAnimationSourceKey {
  const SharedAnimationSourceKey({
    required this.accountSlot,
    required this.fileId,
    required this.format,
    required this.physicalSizeBucket,
    required this.mode,
    this.playbackCycle = 0,
  });

  final int accountSlot;
  final int fileId;
  final SharedAnimationFormat format;
  final int physicalSizeBucket;
  final SharedAnimationMode mode;
  final int playbackCycle;

  @override
  bool operator ==(Object other) =>
      other is SharedAnimationSourceKey &&
      other.accountSlot == accountSlot &&
      other.fileId == fileId &&
      other.format == format &&
      other.physicalSizeBucket == physicalSizeBucket &&
      other.mode == mode &&
      other.playbackCycle == playbackCycle;

  @override
  int get hashCode => Object.hash(
    accountSlot,
    fileId,
    format,
    physicalSizeBucket,
    mode,
    playbackCycle,
  );
}

abstract interface class SharedAnimationLease {
  SharedAnimationSourceKey get key;
  int? get textureId;
  Size? get decodedSize;
  bool get firstFrameReady;

  void updateVisibility({
    required bool visible,
    required double normalizedDistanceToCenter,
  });

  void release();
}

/// Tracks a render object's normalized distance from the current scrollable's
/// viewport center without creating another visibility gate.
///
/// The surrounding surface still owns the authoritative visible/not-visible
/// decision. This helper only supplies the priority signal used by the shared
/// resource governor.
class SharedAnimationViewportTracker {
  SharedAnimationViewportTracker(this.onDistanceChanged);

  final ValueChanged<double> onDistanceChanged;
  ScrollPosition? _position;
  BuildContext? _context;
  bool _scheduled = false;
  bool _disposed = false;

  void attach(BuildContext context) {
    if (_disposed) return;
    _context = context;
    final next = Scrollable.maybeOf(context)?.position;
    if (!identical(next, _position)) {
      _position?.removeListener(_schedule);
      _position = next;
      _position?.addListener(_schedule);
    }
    _schedule();
  }

  void _schedule() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!_disposed) _measure();
    });
  }

  void _measure() {
    final context = _context;
    if (context == null || !context.mounted) return;
    final item = context.findRenderObject();
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (item is! RenderBox ||
        !item.attached ||
        !item.hasSize ||
        viewport is! RenderBox ||
        !viewport.attached ||
        !viewport.hasSize) {
      onDistanceChanged(0);
      return;
    }
    final axis = _position?.axis ?? Axis.vertical;
    final itemCenter = item.localToGlobal(item.size.center(Offset.zero));
    final viewportCenter = viewport.localToGlobal(
      viewport.size.center(Offset.zero),
    );
    final distance = axis == Axis.vertical
        ? (itemCenter.dy - viewportCenter.dy).abs()
        : (itemCenter.dx - viewportCenter.dx).abs();
    final halfExtent = axis == Axis.vertical
        ? viewport.size.height / 2
        : viewport.size.width / 2;
    onDistanceChanged(
      halfExtent <= 0 ? 0 : (distance / halfExtent).clamp(0.0, 1.0),
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _position?.removeListener(_schedule);
    _position = null;
    _context = null;
  }
}

int sharedAnimationSizeBucket(int requestedPixels) {
  const buckets = <int>[32, 64, 96, 128, 192, 256, 384, 512, 720];
  final requested = requestedPixels.clamp(1, buckets.last);
  return buckets.firstWhere(
    (bucket) => requested <= bucket,
    orElse: () => buckets.last,
  );
}

SharedAnimationMode sharedAnimationMode({
  required bool loop,
  required bool static,
}) {
  if (static) return SharedAnimationMode.static;
  return loop
      ? SharedAnimationMode.loop
      : SharedAnimationMode.oncePerVisibility;
}

/// Process-wide quality policy. It never rejects a visible target: pressure
/// changes cadence, while lifecycle and severe memory pressure own pausing.
class AnimationResourceGovernor extends ChangeNotifier {
  AnimationResourceGovernor._();

  static final shared = AnimationResourceGovernor._();

  bool _compact = false;
  bool _severePressure = false;
  bool _foreground = true;
  double _workerUtilization = 0;
  int _missedDeadlines = 0;
  int _textureBytes = 0;
  DateTime? _recoveryStartedAt;

  bool get compact => _compact;
  bool get severePressure => _severePressure;
  bool get foreground => _foreground;
  double get workerUtilization => _workerUtilization;

  /// Target used by the forthcoming native batch decoder. The transitional
  /// FVP source repository still exposes its actual decoder count separately.
  int get targetWorkerCount =>
      defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS
      ? 2
      : 4;

  int get textureBudgetBytes {
    final foregroundBytes = switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => 64 << 20,
      TargetPlatform.macOS => 96 << 20,
      TargetPlatform.windows => 128 << 20,
      TargetPlatform.linux || TargetPlatform.fuchsia => 96 << 20,
    };
    return _compact ? foregroundBytes ~/ 2 : foregroundBytes;
  }

  /// Share half the image budget among visible sources, leaving the other
  /// half for old/new frame overlap while decoding and publishing. Normal
  /// viewports keep their requested resolution; dense views remain bounded.
  int frameSizeFor(int requestedPixels, {required int visibleSources}) {
    final bytes = textureBudgetBytes ~/ (2 * math.max(1, visibleSources));
    final limit = math.max(1, math.sqrt(bytes / 4).floor());
    return requestedPixels.clamp(1, limit);
  }

  void setLifecycle({
    required bool foreground,
    required bool compact,
    required bool severePressure,
  }) {
    if (_foreground == foreground &&
        _compact == compact &&
        _severePressure == severePressure) {
      return;
    }
    _foreground = foreground;
    _compact = compact;
    _severePressure = severePressure;
    _recoveryStartedAt = null;
    notifyListeners();
  }

  void reportLoad({
    required double workerUtilization,
    required int missedDeadlines,
    required int textureBytes,
    DateTime? now,
  }) {
    final nextUtilization = workerUtilization.clamp(0.0, 1.0);
    final overloaded =
        nextUtilization >= _workerUtilization ||
        missedDeadlines > _missedDeadlines ||
        textureBytes > _textureBytes;
    if (overloaded) {
      _recoveryStartedAt = null;
    } else {
      _recoveryStartedAt ??= now ?? DateTime.now();
      if ((now ?? DateTime.now()).difference(_recoveryStartedAt!) <
          const Duration(seconds: 2)) {
        return;
      }
    }
    if (_workerUtilization == nextUtilization &&
        _missedDeadlines == missedDeadlines &&
        _textureBytes == textureBytes) {
      return;
    }
    _workerUtilization = nextUtilization;
    _missedDeadlines = missedDeadlines;
    _textureBytes = textureBytes;
    notifyListeners();
  }

  void reportTextureBytes(int textureBytes) {
    final next = textureBytes.clamp(0, 1 << 62);
    if (_textureBytes == next) return;
    _textureBytes = next;
    notifyListeners();
  }

  SharedAnimationQuality qualityFor(double normalizedDistanceToCenter) {
    if (!_foreground || _severePressure) {
      return SharedAnimationQuality.paused;
    }
    final distance = normalizedDistanceToCenter.clamp(0.0, 1.0);
    if (distance <= .25) return SharedAnimationQuality.full;
    if (_workerUtilization < .70) return SharedAnimationQuality.full;
    if (_workerUtilization < .85) return SharedAnimationQuality.fps15;
    if (_workerUtilization < .95) return SharedAnimationQuality.fps8;
    return SharedAnimationQuality.fps4;
  }

  int frameRateFor(double normalizedDistanceToCenter) =>
      switch (qualityFor(normalizedDistanceToCenter)) {
        SharedAnimationQuality.full => 30,
        SharedAnimationQuality.fps15 => 15,
        SharedAnimationQuality.fps8 => 8,
        SharedAnimationQuality.fps4 => 4,
        SharedAnimationQuality.paused => 0,
      };

  Map<String, int> get debugSnapshot => <String, int>{
    'targetWorkers': targetWorkerCount,
    'workerUtilizationPermille': (_workerUtilization * 1000).round(),
    'missedDeadlines': _missedDeadlines,
    'textureBytes': _textureBytes,
    'textureBudgetBytes': textureBudgetBytes,
    'compact': _compact ? 1 : 0,
    'severePressure': _severePressure ? 1 : 0,
    'foreground': _foreground ? 1 : 0,
  };
}
