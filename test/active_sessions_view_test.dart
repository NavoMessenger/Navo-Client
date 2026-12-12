import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/privacy_detail_views.dart';

void main() {
  group('formatActiveSessionTimestamp', () {
    test('returns an empty value when TDLib has no timestamp', () {
      expect(formatActiveSessionTimestamp(null, 'en_US'), isEmpty);
      expect(formatActiveSessionTimestamp(0, 'en_US'), isEmpty);
    });

    test('formats a valid timestamp with a date and time', () {
      final timestamp =
          DateTime(2026, 9, 21, 8, 30).millisecondsSinceEpoch ~/ 1000;

      final formatted = formatActiveSessionTimestamp(timestamp, 'en_US');

      expect(formatted, contains('Sep'));
      expect(formatted, contains('21'));
      expect(formatted, contains('2026'));
      expect(formatted, contains('8:30'));
    });
  });
}
