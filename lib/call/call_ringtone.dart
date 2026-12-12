import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'call_device_policy.dart';
import 'call_manager.dart';

class CallRingtonePlayer {
  static const _channel = MethodChannel('navo/call_media');

  CallPhase? _phase;
  int _generation = 0;
  bool _playRequested = false;
  Future<void>? _stopping;

  Future<void> syncPhase(CallPhase? phase) async {
    final asset = switch (phase) {
      CallPhase.ringingIncoming => 'assets/call/incoming.wav',
      CallPhase.ringingOutgoing => 'assets/call/outgoing.wav',
      _ => null,
    };
    if (asset == null) return stop();
    if (!CallDevicePolicy.current.nativeMedia || phase == _phase) return;

    final generation = ++_generation;
    _phase = phase;
    try {
      await _stopPlayback();
      if (generation != _generation) return;
      final data = await rootBundle.load(asset);
      if (generation != _generation) return;
      _playRequested = true;
      await _channel.invokeMethod<void>('startRingtone', {
        'audio': data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        ),
        'incoming': phase == CallPhase.ringingIncoming,
      });
    } catch (error) {
      if (generation != _generation) return;
      debugPrint('[call-ringtone] playback failed: $error');
      await stop();
    }
  }

  Future<void> stop() {
    _generation++;
    _phase = null;
    return _stopPlayback();
  }

  Future<void> _stopPlayback() async {
    if (!_playRequested) {
      await _stopping;
      return;
    }
    _playRequested = false;
    final stopping = _channel.invokeMethod<void>('stopRingtone').catchError((
      Object error,
    ) {
      debugPrint('[call-ringtone] stop failed: $error');
    });
    _stopping = stopping;
    try {
      await stopping;
    } finally {
      if (identical(_stopping, stopping)) _stopping = null;
    }
  }

  Future<void> dispose() => stop();
}
