//
//  system_font_catalog.dart
//
//  Lists platform-installed font families for the text font picker.
//

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

class SystemFontCatalog {
  SystemFontCatalog._();

  static const MethodChannel _channel = MethodChannel('navo/fonts');

  static List<String>? _cached;
  static Future<List<String>>? _loading;

  /// Share the expensive native enumeration across font pickers. A failure is
  /// retryable; explicit refresh also supports fonts installed during this run.
  static Future<List<String>> loadFonts({bool forceRefresh = false}) {
    if (forceRefresh) _cached = null;
    final cached = _cached;
    if (cached != null) return Future.value(cached);
    return _loading ??= _readFonts().whenComplete(() => _loading = null);
  }

  static Future<List<String>> _readFonts() async {
    try {
      final result = await _channel.invokeListMethod<String>('listFonts');
      if (result == null) return const [];
      final names = result
          .map((font) => font.trim())
          .where((font) => font.isNotEmpty)
          .toSet();
      final keyed = names.map((name) => (name, name.toLowerCase())).toList()
        ..sort((a, b) => a.$2.compareTo(b.$2));
      final fonts = List<String>.unmodifiable(keyed.map((entry) => entry.$1));
      _cached = fonts;
      return fonts;
    } catch (_) {
      return const [];
    }
  }

  @visibleForTesting
  static void resetCache() {
    _cached = null;
    _loading = null;
  }

  static Future<List<String>> normalizeFamilies(List<String> families) async {
    try {
      final result = await _channel.invokeListMethod<String>(
        'normalizeFontFamilies',
        families,
      );
      if (result == null || result.length != families.length) return families;
      return [
        for (var i = 0; i < result.length; i++)
          result[i].trim().isEmpty ? families[i] : result[i].trim(),
      ];
    } catch (_) {
      return families;
    }
  }
}
