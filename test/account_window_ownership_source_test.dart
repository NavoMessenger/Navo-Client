import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all AccountStore activity changes use the ordered commit entry', () {
    final source = File('lib/auth/account_store.dart').readAsStringSync();

    expect(
      RegExp(r'TdClient\.shared\.setActive\(').allMatches(source).length,
      1,
      reason: 'setActive must only occur inside _commitActiveSlot',
    );
    expect(
      RegExp(r'_activeAccountChanged\(').allMatches(source).length,
      2,
      reason: 'only the commit helper may notify account-scoped surfaces',
    );
    expect(source, contains('_activeSlot = committedSlot;'));
    expect(
      source.indexOf('_activeSlot = committedSlot;'),
      lessThan(source.indexOf('_activeAccountChanged(previousSlot);')),
    );
    expect(source, contains('clientId: TdClient.shared.clientId(_activeSlot)'));
  });
}
