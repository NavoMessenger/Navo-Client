import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Encode Telegram's packed five-bit amplitudes for TDLib's JSON bytes field.
String encodeVoiceWaveform(List<int> samples) {
  if (samples.isEmpty) return '';
  final bytes = Uint8List((samples.length * 5 + 7) ~/ 8);
  for (var i = 0; i < samples.length; i++) {
    final bit = i * 5;
    final value = samples[i].clamp(0, 31) << (bit % 8);
    bytes[bit ~/ 8] |= value & 255;
    if (bit ~/ 8 + 1 < bytes.length) bytes[bit ~/ 8 + 1] |= value >> 8;
  }
  return base64Encode(bytes);
}

/// Bounded peak envelope. Coarsen consecutive time bins together so a long
/// recording retains its entire history rather than only its final seconds.
class RecordedVoiceWaveform {
  final _peaks = <double>[];
  var _stride = 1;
  var _pendingCount = 0;
  var _pendingPeak = 0.0;

  void addLevel(double level) {
    if (!level.isFinite) return;
    _pendingPeak = math.max(_pendingPeak, math.max(0, level));
    if (++_pendingCount < _stride) return;
    _peaks.add(_pendingPeak);
    _pendingPeak = 0;
    _pendingCount = 0;
    if (_peaks.length == 2048) {
      for (var i = 0; i < 1024; i++) {
        _peaks[i] = math.max(_peaks[i * 2], _peaks[i * 2 + 1]);
      }
      _peaks.length = 1024;
      _stride *= 2;
    }
  }

  String encode() {
    final peaks = [..._peaks, if (_pendingCount > 0) _pendingPeak];
    if (peaks.isEmpty) return '';
    final maxPeak = peaks.reduce(math.max);
    final samples = List<int>.generate(100, (i) {
      final start = i * peaks.length ~/ 100;
      final end = math.max(start + 1, (i + 1) * peaks.length ~/ 100);
      var peak = 0.0;
      for (var j = start; j < math.min(end, peaks.length); j++) {
        peak = math.max(peak, peaks[j]);
      }
      return maxPeak <= 0 ? 0 : (math.sqrt(peak / maxPeak) * 31).round();
    });
    return encodeVoiceWaveform(samples);
  }
}

Map<String, dynamic> voiceNoteInput(
  String path,
  int duration,
  String waveform, {
  bool once = false,
}) => {
  '@type': 'inputMessageVoiceNote',
  if (once)
    'self_destruct_type': {'@type': 'messageSelfDestructTypeImmediately'},
  'voice_note': {
    '@type': 'inputVoiceNote',
    'voice_note': {'@type': 'inputFileLocal', 'path': path},
    'duration': duration,
    'waveform': waveform,
  },
};
