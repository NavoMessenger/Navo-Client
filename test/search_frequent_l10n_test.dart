import 'package:flutter_test/flutter_test.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/l10n/messages/en.dart';
import 'package:navo/l10n/messages/zh_hans.dart';

void main() {
  test('frequent contacts l10n key exists in zh and en', () {
    expect(
      zhHansMessages[AppStringKeys.chatsSearchFrequentContacts],
      '常用联系人',
    );
    expect(
      enMessages[AppStringKeys.chatsSearchFrequentContacts],
      'Frequent',
    );
  });
}
