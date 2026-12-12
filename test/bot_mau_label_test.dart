import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  group('TDParse.botActiveUserCount', () {
    test('reads active_user_count from userTypeBot', () {
      final user = <String, dynamic>{
        '@type': 'user',
        'type': {
          '@type': 'userTypeBot',
          'active_user_count': 12345,
        },
      };
      expect(TDParse.botActiveUserCount(user), 12345);
      expect(TDParse.botMonthlyActiveUsersLabel(user), isNotEmpty);
      expect(
        TDParse.botMonthlyActiveUsersLabel(user),
        contains('12'),
      );
    });

    test('returns 0 for regular users and empty label', () {
      final user = <String, dynamic>{
        '@type': 'user',
        'type': {'@type': 'userTypeRegular'},
      };
      expect(TDParse.botActiveUserCount(user), 0);
      expect(TDParse.botMonthlyActiveUsersLabel(user), isEmpty);
      expect(TDParse.botMonthlyActiveUsersLabelForCount(0), isEmpty);
    });
  });
}
