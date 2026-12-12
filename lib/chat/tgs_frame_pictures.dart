import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:lottie/lottie.dart';

import '../app/thermal_work_metrics.dart';

/// Extra loop frames only: each renderer still owns its current picture.
/// A global budget prevents a long animation or many sources retaining every
/// frame. Taking a frame transfers ownership back to its renderer.
class TgsPictureHistory {
  TgsPictureHistory({this.maxFrames = 96, this.maxBytes = 8 * 1024 * 1024});

  final int maxFrames;
  final int maxBytes;
  final _pictures = <(Object, double), ui.Picture>{};
  int _bytes = 0;
  int get length => _pictures.length;
  int get bytes => _bytes;

  void clear() {
    for (final picture in _pictures.values) {
      picture.dispose();
    }
    _pictures.clear();
    _bytes = 0;
  }

  ui.Picture? take(Object owner, double frame) {
    final picture = _pictures.remove((owner, frame));
    if (picture != null) _bytes -= picture.approximateBytesUsed;
    return picture;
  }

  void put(Object owner, double frame, ui.Picture picture) {
    final old = take(owner, frame);
    old?.dispose();
    _pictures[(owner, frame)] = picture;
    _bytes += picture.approximateBytesUsed;
    while (_pictures.length > maxFrames || _bytes > maxBytes) {
      final oldest = _pictures.keys.first;
      final evicted = take(oldest.$1, oldest.$2)!;
      evicted.dispose();
    }
  }

  void removeOwner(Object owner) {
    for (final key
        in _pictures.keys.where((k) => identical(k.$1, owner)).toList()) {
      take(key.$1, key.$2)!.dispose();
    }
  }
}

/// Records the exact frames selected by Lottie, without changing its timeline,
/// frame rate, vector resolution or placement tint. Static/held frames reuse
/// their commands; a returning loop frame can reuse a bounded history entry.
class TgsFramePictures {
  TgsFramePictures({
    required this.drawable,
    required this.size,
    required this.history,
    this.cacheHistory = true,
  });

  final LottieDrawable drawable;
  final int size;
  final TgsPictureHistory history;
  final bool cacheHistory;
  ui.Picture? _picture;
  double? _frame;
  double? _requestedFrame;
  bool _drawableMatchesPicture = false;
  bool _disposed = false;
  bool get hasPicture => _picture != null;

  ui.Picture? pictureFor(double progress) {
    if (_disposed) return null;
    ui.PictureRecorder? recorder;
    try {
      // Use the same public quantization as Lottie before touching its layer
      // graph. A cached picture already contains that frame's exact commands.
      final frame = drawable.composition.roundProgress(
        progress,
        frameRate: drawable.frameRate ?? FrameRate.composition,
      );
      if (_picture != null && _requestedFrame == frame) {
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.tgsPictureReuses);
        ThermalWorkMetrics.shared.add(
          ThermalWorkCounter.tgsProgressCallsAvoided,
        );
        return _picture;
      }
      final cached = history.take(this, frame);
      if (cached != null) {
        ThermalWorkMetrics.shared.add(
          ThermalWorkCounter.tgsHistoryModelUpdatesAvoided,
        );
        _replace(cached, frame, drawableMatches: false);
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.tgsPictureReuses);
        ThermalWorkMetrics.shared.add(
          ThermalWorkCounter.tgsProgressCallsAvoided,
        );
        return cached;
      }
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.tgsProgressCalls);
      final changed = drawable.setProgress(progress);
      if (_picture != null && _drawableMatchesPicture && !changed) {
        _requestedFrame = frame;
        ThermalWorkMetrics.shared.add(ThermalWorkCounter.tgsPictureReuses);
        return _picture;
      }
      recorder = ui.PictureRecorder();
      drawable.draw(
        Canvas(recorder),
        Offset.zero & Size.square(size.toDouble()),
        fit: BoxFit.contain,
        alignment: Alignment.center,
      );
      final next = recorder.endRecording();
      _replace(next, frame);
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.tgsPictureRecords);
      return next;
    } catch (_) {
      _drawableMatchesPicture = false;
      if (recorder != null && recorder.isRecording) {
        recorder.endRecording().dispose();
      }
      return _picture;
    }
  }

  void _replace(ui.Picture next, double frame, {bool drawableMatches = true}) {
    final previous = _picture;
    final previousFrame = _frame;
    _picture = next;
    _frame = frame;
    _requestedFrame = frame;
    _drawableMatchesPicture = drawableMatches;
    if (previous != null && previousFrame != null) {
      if (cacheHistory) {
        history.put(this, previousFrame, previous);
      } else {
        previous.dispose();
      }
    }
  }

  void clearHistory() => history.removeOwner(this);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    history.removeOwner(this);
    _picture?.dispose();
    _picture = null;
  }
}
