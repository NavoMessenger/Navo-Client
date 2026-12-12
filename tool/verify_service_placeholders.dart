// Standalone check for service-message placeholder interpolation rules.
// Mirrors lib/l10n/telegram_language_controller.dart::_interpolate.

void main() {
  final unresolved = RegExp(r'%\d+\$[sd@]|%[sd@]|\{(?:value\d+|user|name)\}');
  final cases = <String, bool>{
    r'%1$s 已加入 Telegram!': true,
    '对方已加入 Telegram': false,
    '自动删除消息已设为{value1}': true,
    '群名称已修改为 hello': false,
    r'Forwarded from %1$@': true,
    r'Pinned %2$d': true,
    'hello %@ world': true,
  };
  for (final e in cases.entries) {
    final got = unresolved.hasMatch(e.key);
    if (got != e.value) {
      throw StateError('regex fail for [${e.key}]: got $got want ${e.value}');
    }
  }

  final androidJoined = interpolate(r'%1$s 已加入 Telegram!', const {});
  if (!unresolved.hasMatch(androidJoined)) {
    throw StateError('expected unresolved for empty placeholders');
  }

  final filled = interpolate(r'%1$s 已加入 Telegram!', {'value1': 'Alice'});
  if (filled != 'Alice 已加入 Telegram!') {
    throw StateError('positional fill failed: $filled');
  }
  if (unresolved.hasMatch(filled)) {
    throw StateError('filled still unresolved: $filled');
  }

  final multi = interpolate(r'%1$s invited %2$s', {
    'value1': 'A',
    'value2': 'B',
  });
  if (multi != 'A invited B') {
    throw StateError('multi positional failed: $multi');
  }

  final duration = interpolate(r'Auto-delete set to %1$d', {'value1': 7});
  if (duration != 'Auto-delete set to 7') {
    throw StateError('numeric positional failed: $duration');
  }

  // ignore: avoid_print
  print('all checks passed');
}

String interpolate(String template, Map<String, Object?> placeholders) {
  var result = template;
  final valueIndexKey = RegExp(r'^value(\d+)$');
  placeholders.forEach((key, value) {
    if (value == null) return;
    final replacement = '$value';
    result = result
        .replaceAll('{$key}', replacement)
        .replaceAll('%$key%', replacement);
    final match = valueIndexKey.firstMatch(key);
    if (match != null) {
      final index = match.group(1)!;
      result = result
          .replaceAll('%$index\$s', replacement)
          .replaceAll('%$index\$d', replacement)
          .replaceAll('%$index\$@', replacement);
    }
  });
  final value1 = placeholders['value1'];
  if (value1 != null) {
    final replacement = '$value1';
    result = result
        .replaceAll('{user}', replacement)
        .replaceAll('{name}', replacement)
        .replaceAll('%@', replacement);
  }
  return result;
}
