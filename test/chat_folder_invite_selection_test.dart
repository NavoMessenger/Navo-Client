import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_folder_invite_sheet.dart';
import 'package:navo/chat/telegram_link_parser.dart';
import 'package:navo/l10n/app_localizations.dart';

void main() {
  test('folder invite only submits selected missing chats in TDLib order', () {
    final info = <String, dynamic>{
      'missing_chat_ids': ['101', 202, '303'],
      'added_chat_ids': ['404'],
    };
    expect(selectedChatFolderInviteIds(info, {303, 101, 404}), [101, 303]);
    expect(selectedChatFolderInviteIds(info, {}), isEmpty);
  });

  test('t.me/addlist stays in the Telegram deep-link flow', () {
    const url = 'https://t.me/addlist/E9VBXBNJByQ4YjI1';
    final target = TelegramLinkParser.parse(url);
    expect(target, isNotNull);
    expect(target!.normalizedUrl, url);
    expect(target.opensExternally, isFalse);
  });

  test('folder invite actions are localized in every supported locale', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final key = AppLocalizations.localeKeyFor(locale);
      expect(
        AppStrings.tForLocale(key, AppStringKeys.chatFolderInviteAdd),
        isNot(AppStringKeys.chatFolderInviteAdd),
      );
      expect(
        AppStrings.tForLocale(key, AppStringKeys.chatFolderInviteSelected, {
          'value1': '2',
          'value2': '3',
        }),
        contains('2'),
      );
    }
  });
}
