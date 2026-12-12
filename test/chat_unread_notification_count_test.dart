import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';

void main() {
  test('reconciles a newly arrived mention or reaction contribution', () {
    expect(
      reconcileUnreadNotificationCount(
        2,
        previousContribution: 0,
        nextContribution: 1,
      ),
      3,
    );
    expect(
      reconcileUnreadNotificationCount(
        4,
        previousContribution: 0,
        nextContribution: 2,
      ),
      6,
    );
  });

  test('reconciles a message-level read/update without going negative', () {
    expect(
      reconcileUnreadNotificationCount(
        3,
        previousContribution: 2,
        nextContribution: 0,
      ),
      1,
    );
    expect(
      reconcileUnreadNotificationCount(
        0,
        previousContribution: 1,
        nextContribution: 0,
      ),
      0,
    );
  });
}
