import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Opt-in schema-only logging for release-device investigations. Never retain
/// message text, identifiers, URLs, callback data, or other scalar values.
abstract final class MessageContentDiagnostics {
  static const enabled = bool.fromEnvironment(
    'NAVO_MESSAGE_SCHEMA_DIAGNOSTICS',
  );
  static final Set<String> _seen = <String>{};
  static const maxShapes = 32;
  static Future<void> _persistTail = Future<void>.value();

  static void observe(Map<String, dynamic>? content, Object? replyMarkup) {
    if (!enabled || content == null || _seen.length >= maxShapes) return;
    final shape = describe(content, replyMarkup);
    if (_seen.add(shape)) {
      debugPrint('[Navo][MessageSchema] $shape');
      if (Platform.isAndroid) {
        _persistTail = _persistTail.then((_) => _persist(shape));
      }
    }
  }

  static Future<void> _persist(String shape) async {
    try {
      final directory = await getExternalStorageDirectory();
      if (directory == null) return;
      await File(
        '${directory.path}/message-schema-$pid.log',
      ).writeAsString('$shape\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  @visibleForTesting
  static String describe(Map<String, dynamic> content, Object? replyMarkup) {
    final types = <String>{};
    var budget = 64;
    void visit(Object? value, int depth) {
      if (depth > 6 || budget-- <= 0) return;
      if (value is Map) {
        final type = value['@type'];
        if (type is String &&
            RegExp(r'^[A-Za-z][A-Za-z0-9]{0,79}$').hasMatch(type)) {
          types.add(type);
        }
        for (final child in value.values) {
          if (child is Map || child is List) visit(child, depth + 1);
        }
      } else if (value is List) {
        for (final child in value.take(8)) {
          visit(child, depth + 1);
        }
      }
    }

    visit(content, 0);
    visit(replyMarkup, 0);
    return (types.toList()..sort()).join(',');
  }
}
