import 'package:flutter_test/flutter_test.dart';
import 'package:navo/l10n/messages/de.dart';
import 'package:navo/l10n/messages/en.dart';
import 'package:navo/l10n/messages/es.dart';
import 'package:navo/l10n/messages/fr.dart';
import 'package:navo/l10n/messages/ja.dart';
import 'package:navo/l10n/messages/ko.dart';
import 'package:navo/l10n/messages/zh_hans.dart';
import 'package:navo/l10n/messages/zh_hant.dart';

void main() {
  final tables = {
    'zhHans': zhHansMessages,
    'zhHant': zhHantMessages,
    'en': enMessages,
    'ja': jaMessages,
    'ko': koMessages,
    'fr': frMessages,
    'de': deMessages,
    'es': esMessages,
  };
  Set<String> keys(Map<String, String> table) =>
      table.keys.where((k) => k.startsWith('discovery')).toSet();
  List<String> parameters(String text) =>
      RegExp(r'\{\w+\}').allMatches(text).map((m) => m[0]!).toList()..sort();
  for (final entry in tables.entries) {
    test('Discovery copy and parameters in ${entry.key}', () {
      final table = entry.value;
      expect(keys(table), keys(zhHansMessages));
      for (final k in keys(zhHansMessages)) {
        final value = table[k]!;
        expect(value.trim(), isNotEmpty, reason: k);
        expect(parameters(value), parameters(zhHansMessages[k]!), reason: k);
        if (['fr', 'es', 'de', 'en'].contains(entry.key)) {
          expect(value, isNot(matches(RegExp(r'[\u3400-\u9fff]'))), reason: k);
        }
      }
      for (final k in ['plusDescription', 'plusActiveDescription']) {
        expect(table[k], contains('30'));
        expect(table[k], contains('100'));
      }
    });
  }
}
