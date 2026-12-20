import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

const miniAppUploadChannel = MethodChannel('navo/mini_app_upload');

/// Bind file selections to the requesting document, including during a
/// permission prompt. Navigation or disposal invalidates outstanding results.
class MiniAppUpload {
  int _document = 0;
  bool _busy = false;
  bool _closed = false;

  void invalidate() => _document++;
  void close() => _closed = true;

  Future<List<String>> choose(FileSelectorParams params) async {
    if (_busy || _closed || params.mode == FileSelectorMode.save) return [];
    final document = _document;
    bool current() => !_closed && _document == document;
    _busy = true;
    try {
      final multiple = params.mode == FileSelectorMode.openMultiple;
      final types = params.acceptTypes
          .expand((value) => value.split(','))
          .map((s) => s.trim().toLowerCase())
          .where((s) => s.startsWith('.') || s.contains('/'))
          .toSet();
      if (types.contains('*/*')) types.clear();
      String? capture;
      if (params.isCaptureEnabled && !multiple && types.isNotEmpty) {
        for (final kind in ['image', 'video']) {
          if (types.every((s) => s.startsWith('$kind/'))) {
            if (await Permission.camera.request().isGranted) capture = kind;
            break;
          }
        }
      }
      if (!current()) return [];
      final files = await miniAppUploadChannel.invokeListMethod<String>(
        'choose',
        {'types': types.toList(), 'multiple': multiple, 'capture': capture},
      );
      if (!current() || files == null) return [];
      final selected = files.where((value) {
        final uri = Uri.tryParse(value);
        return uri != null && uri.scheme == 'content' && uri.host.isNotEmpty;
      }).toSet();
      return multiple ? selected.toList() : selected.take(1).toList();
    } on Exception {
      // Always settle WebChromeClient's callback, even when the host is gone.
      return [];
    } finally {
      _busy = false;
    }
  }
}
