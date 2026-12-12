import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  group('TDParse.isDeletedUser', () {
    test('only hides a peer explicitly deleted by TDLib', () {
      expect(
        TDParse.isDeletedUser(const {
          'type': {'@type': 'userTypeDeleted'},
        }),
        isTrue,
      );
      expect(
        TDParse.isDeletedUser(const {
          'type': {'@type': 'userTypeUnknown'},
        }),
        isFalse,
      );
    });

    test(
      'does not hide a normal user while deleted-chat filtering is enabled',
      () {
        expect(
          TDParse.isDeletedUser(const {
            'type': {'@type': 'userTypeRegular'},
          }),
          isFalse,
        );
      },
    );
  });
}
