import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/link_handler.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test('classifies TDLib username-not-found errors', () {
    for (final message in const [
      'USERNAME_NOT_OCCUPIED',
      'Username invalid',
      'Chat not found',
      'USER_NOT_FOUND',
    ]) {
      expect(
        isTelegramUsernameNotFoundError(
          TdError({'@type': 'error', 'code': 400, 'message': message}),
        ),
        isTrue,
      );
    }
    expect(
      isTelegramUsernameNotFoundError(
        TdError({
          '@type': 'error',
          'code': 429,
          'message': 'Too Many Requests',
        }),
      ),
      isFalse,
    );
  });
}
