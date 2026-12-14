import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';

abstract class GroupCallMediaEngine {
  Stream<Map<String, dynamic>> get events;
  Future<bool> available();
  Future<Map<String, dynamic>> create(int session);
  Future<void> connect(String payload);
  Future<void> stop();
  Future<dynamic> command(
    String method, [
    Map<String, dynamic> args = const {},
  ]);
}

class NativeGroupCallMediaEngine implements GroupCallMediaEngine {
  static const methods = MethodChannel('navo/group_call_media');
  int? _session;
  static const channel = EventChannel('navo/group_call_media/events');
  // EventChannel already broadcasts and cancels the native sink on last cancel.
  static final Stream<Map<String, dynamic>> _events = channel
      .receiveBroadcastStream()
      .where((e) => e is Map)
      .map((e) => Map<String, dynamic>.from(e as Map));
  @override
  Stream<Map<String, dynamic>> get events => _events;
  @override
  Future<bool> available() async {
    return await methods.invokeMethod<bool>('isAvailable') ?? false;
  }

  @override
  Future<Map<String, dynamic>> create(int session) async {
    _session = session;
    return Map<String, dynamic>.from(
      await methods.invokeMapMethod('create', {'session': session}) ?? {},
    );
  }

  @override
  Future<void> connect(String payload) =>
      command('connect', {'payload': payload});
  @override
  Future<void> stop() async {
    final session = _session;
    if (session == null) return;
    await command('stop');
    if (_session == session) _session = null;
  }

  @override
  Future<dynamic> command(
    String method, [
    Map<String, dynamic> args = const {},
  ]) => methods.invokeMethod(method, {...args, 'session': _session});
}

Future<void> requireGroupCallMedia(GroupCallMediaEngine engine) async {
  try {
    if (!await engine.available()) throw StateError('media_component_missing');
  } on MissingPluginException {
    throw StateError('media_component_missing');
  } on PlatformException {
    throw StateError('media_initialization_failed');
  }
}

/// Decode TDLib Data (JSON bytes are base64) before crossing the native bridge.
Uint8List groupCallDataBytes(String value) => const Base64Codec().decode(value);
