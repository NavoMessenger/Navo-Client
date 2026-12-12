//
//  navo_clipboard.dart
//
//  Dart facade for the `navo/clipboard` MethodChannel — read (composer paste)
//  and write (desktop media viewers / document copy).
//

import '../chat/outgoing_media_files.dart';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NavoClipboard {
  NavoClipboard._();

  static const _channel = MethodChannel('navo/clipboard');

  /// Writes raw image bytes to the system clipboard. Returns false when the
  /// platform channel is missing or the write fails.
  static Future<bool> writeImage(
    Uint8List bytes, {
    String mimeType = 'image/png',
  }) async {
    if (bytes.isEmpty) return false;
    try {
      await _channel.invokeMethod<void>('writeImage', {
        'data': bytes,
        'mimeType': mimeType,
      });
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('NavoClipboard.writeImage: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('NavoClipboard.writeImage: $e');
      return false;
    }
  }

  /// Writes one or more local file paths to the system clipboard (file URLs /
  /// HDROP) so Finder / Explorer / composer paste can consume them.
  static Future<bool> writeFiles(List<String> paths) async {
    final cleaned = paths.where((p) => p.trim().isNotEmpty).toList();
    if (cleaned.isEmpty) return false;
    try {
      await _channel.invokeMethod<void>('writeFiles', {'paths': cleaned});
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('NavoClipboard.writeFiles: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('NavoClipboard.writeFiles: $e');
      return false;
    }
  }

  /// iOS's stock Clipboard.getData synchronously pulls UIPasteboard.string
  /// on the platform thread. Providers transfer cross-app text asynchronously.
  static Future<ClipboardData?> readText() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final text = await _channel.invokeMethod<String>('readText');
        return text == null ? null : ClipboardData(text: text);
      } on MissingPluginException {
        // Older hosts/test engines keep their standard text implementation.
      } on PlatformException {
        return null; // Denied/unavailable: don't request the same paste again.
      }
    }
    return Clipboard.getData(Clipboard.kTextPlain);
  }

  static Future<Map<String, dynamic>?> readImage() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('readImage');
      return map;
    } on MissingPluginException {
      return null;
    }
  }

  /// Reads the URI supplied by an Android keyboard when no bytes accompanied
  /// commitContent. Never substitutes the current clipboard for that URI.
  static Future<Map<String, dynamic>?> readInsertedContent(
    String uri,
    String mimeType,
  ) async => _channel.invokeMapMethod<String, dynamic>('readInsertedContent', {
    'uri': uri,
    'mimeType': mimeType,
  });

  /// 剪贴板文件：路径 + 原始 MIME 类型（iOS UTType / Android ContentResolver
  /// 提供）。类型来自系统，不再由扩展名推断。
  static Future<List<({String path, String? mimeType})>> readFiles() async {
    try {
      final result = await _channel.invokeMethod<List<dynamic>>('readFiles');
      if (result == null) return const [];
      final out = <({String path, String? mimeType})>[];
      for (final raw in result) {
        if (raw is List) {
          final path = raw.isNotEmpty ? raw[0] as String? : null;
          final mime = raw.length > 1 ? raw[1] as String? : null;
          if (path != null && path.isNotEmpty) {
            if (raw.length > 2 && raw[2] == 'owned')
              OutgoingMediaFiles.register(path);
            out.add((path: path, mimeType: mime));
          }
        } else if (raw is String && raw.isNotEmpty) {
          // 兼容旧格式（仅路径）。
          out.add((path: raw, mimeType: null));
        }
      }
      return out;
    } on MissingPluginException {
      return const [];
    } catch (_) {
      rethrow;
    }
  }
}

/// Lets fullscreen media viewers forward Cmd/Ctrl+V into the active chat
/// composer without owning a [ChatInputBar] reference.
///
/// Handlers form a stack so a temporary host (e.g. [MediaSendSheet]) can sit
/// on top of the composer without permanently replacing it.
class DesktopComposerPasteBridge {
  DesktopComposerPasteBridge._();

  static final List<Future<bool> Function()> _stack = [];

  static void register(Future<bool> Function() handler) {
    _stack.remove(handler);
    _stack.add(handler);
  }

  static void unregister(Future<bool> Function() handler) {
    _stack.remove(handler);
  }

  static Future<bool> paste() async {
    if (_stack.isEmpty) return false;
    final handler = _stack.last;
    try {
      return await handler();
    } catch (_) {
      return false;
    }
  }
}

/// iOS keyboard suggestions invoke UIKit paste:, bypassing Flutter's toolbar.
/// Only the focused chat composer owns this bridge; other fields keep their
/// original native text-paste behavior.
class MobileComposerPasteBridge {
  static Object? _owner;
  static Future<bool> Function()? _handler;
  static Future<bool> Function()? _textHandler;
  static bool _textEnabled = false;
  static bool _installed = false;
  static bool _enabled = false;
  static final Set<Object> _busyOwners = {};

  static void activate(
    Object owner,
    Future<bool> Function() handler, {
    Future<bool> Function()? textHandler,
  }) {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    _owner = owner;
    _handler = handler;
    _textHandler = textHandler;
    if (!_installed) {
      _installed = true;
      NavoClipboard._channel.setMethodCallHandler((call) async {
        final owner = _owner;
        final handler = switch (call.method) {
          'keyboardPaste' => _handler,
          'keyboardTextPaste' => _textHandler,
          _ => null,
        };
        if (handler == null || owner == null || !_busyOwners.add(owner))
          return false;
        try {
          return await handler();
        } finally {
          _busyOwners.remove(owner);
        }
      });
    }
    _setEnabled(true);
  }

  static void deactivate(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _handler = null;
    _textHandler = null;
    _setEnabled(false);
  }

  static void _setEnabled(bool enabled) {
    final textEnabled = enabled && _textHandler != null;
    if (_enabled == enabled && _textEnabled == textEnabled) return;
    _enabled = enabled;
    _textEnabled = textEnabled;
    NavoClipboard._channel
        .invokeMethod<bool>('setKeyboardPasteEnabled', {
          'enabled': enabled,
          'textEnabled': textEnabled,
        })
        .catchError((Object _) => false);
  }
}
