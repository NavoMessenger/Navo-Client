import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Desktop voice recording via native backends:
/// - macOS: AVAudioRecorder (AAC/M4A)
/// - Windows: waveIn → PCM WAV
///
/// flutter_sound has no working desktop backend, and permission_handler has no
/// macOS implementation — both are bypassed here.
class DesktopVoiceRecorder {
  DesktopVoiceRecorder._();
  static final DesktopVoiceRecorder shared = DesktopVoiceRecorder._();

  static const _channel = MethodChannel('navo/voice_recorder');

  static bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows);

  Future<bool> get isSupported async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// macOS can distinguish a prior refusal from missing microphone hardware.
  Future<String> get permissionStatus async {
    if (!Platform.isMacOS) return 'unknown';
    try {
      return await _channel.invokeMethod<String>('permissionStatus') ??
          'unknown';
    } catch (_) {
      return 'unknown';
    }
  }

  /// Requests microphone access. Returns false if denied.
  Future<bool> prepare() async {
    try {
      return await _channel.invokeMethod<bool>('prepare') ?? false;
    } on PlatformException catch (error) {
      debugPrint('desktop voice prepare failed: $error');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> start(String path) async {
    await _channel.invokeMethod<void>('start', {'path': path});
  }

  /// Linear microphone peak, used only while recording to build the envelope.
  Future<double?> get peakLevel async {
    try {
      return await _channel.invokeMethod<double>('peakLevel');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<String?> stop() async {
    return _channel.invokeMethod<String>('stop');
  }

  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }
}
