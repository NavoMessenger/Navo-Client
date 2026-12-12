//
//  text_input_clamp.dart
//
//  macOS (and some other) IMEs can report caret / composing offsets past
//  text.length. Flutter's TextEditingValue.fromJSON asserts on that in debug
//  and can break EditableText in release. Clamp platform payloads early, and
//  sanitize TextEditingValue for controller-side updates.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Binding that wraps the binary messenger so text-input platform messages
/// are clamped before [TextInput] deserializes them.
class NavoWidgetsFlutterBinding extends WidgetsFlutterBinding {
  static WidgetsBinding ensureInitialized() {
    try {
      return WidgetsBinding.instance;
    } catch (_) {
      NavoWidgetsFlutterBinding();
      return WidgetsBinding.instance;
    }
  }

  @override
  BinaryMessenger createBinaryMessenger() {
    return ClampingTextInputBinaryMessenger(super.createBinaryMessenger());
  }
}

/// Intercepts `flutter/textinput` messages and clamps selection / composing.
class ClampingTextInputBinaryMessenger extends BinaryMessenger {
  ClampingTextInputBinaryMessenger(this._inner);

  final BinaryMessenger _inner;
  static const _channel = 'flutter/textinput';

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) {
    // ignore: deprecated_member_use — required by BinaryMessenger interface
    return _inner.handlePlatformMessage(channel, data, callback);
  }

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    return _inner.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    if (channel != _channel || handler == null) {
      _inner.setMessageHandler(channel, handler);
      return;
    }
    _inner.setMessageHandler(channel, (ByteData? message) {
      return handler(clampTextInputPlatformMessage(message));
    });
  }
}

/// Clamps offsets in a raw `flutter/textinput` method call payload.
@visibleForTesting
ByteData? clampTextInputPlatformMessage(ByteData? message) {
  if (message == null) return null;
  try {
    final call = _codec.decodeMethodCall(message);
    if (call.method != 'TextInputClient.updateEditingState') {
      return message;
    }
    final args = call.arguments;
    if (args is! List || args.length < 2 || args[1] is! Map) {
      return message;
    }
    final map = Map<String, dynamic>.from(args[1] as Map);
    final text = map['text'];
    if (text is! String) return message;
    final len = text.length;
    final changed =
        _clampKeyedOffset(map, 'selectionBase', len) |
        _clampKeyedOffset(map, 'selectionExtent', len) |
        _clampKeyedOffset(map, 'composingBase', len) |
        _clampKeyedOffset(map, 'composingExtent', len);
    if (!changed) return message;
    final nextArgs = List<dynamic>.from(args);
    nextArgs[1] = map;
    return _codec.encodeMethodCall(MethodCall(call.method, nextArgs));
  } catch (_) {
    return message;
  }
}

const _codec = StandardMethodCodec();

bool _clampKeyedOffset(Map<String, dynamic> map, String key, int len) {
  final raw = map[key];
  if (raw is! int) return false;
  // Negative offsets (-1) mean "no selection / no composing".
  if (raw < 0 || raw <= len) return false;
  map[key] = len;
  return true;
}
