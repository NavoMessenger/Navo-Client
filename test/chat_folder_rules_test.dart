import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/chat_folder_rules.dart';

void main() {
  const contact = ChatFolderFacts(
    isPrivate: true,
    isContact: true,
    isBot: false,
    isGroup: false,
    isChannel: false,
    isMuted: false,
    isRead: false,
    isArchived: false,
  );

  test('matches the automatic rule for a contact', () {
    expect(matchesChatFolderRules({'include_contacts': true}, contact), isTrue);
    expect(
      matchesChatFolderRules({'include_non_contacts': true}, contact),
      isFalse,
    );
  });

  test('exclusions override matching inclusion rules', () {
    const mutedContact = ChatFolderFacts(
      isPrivate: true,
      isContact: true,
      isBot: false,
      isGroup: false,
      isChannel: false,
      isMuted: true,
      isRead: false,
      isArchived: false,
    );

    expect(
      matchesChatFolderRules({
        'include_contacts': true,
        'exclude_muted': true,
      }, mutedContact),
      isFalse,
    );
  });

  test('bots do not match the non-contact user rule', () {
    const bot = ChatFolderFacts(
      isPrivate: true,
      isContact: false,
      isBot: true,
      isGroup: false,
      isChannel: false,
      isMuted: false,
      isRead: false,
      isArchived: false,
    );

    expect(
      matchesChatFolderRules({'include_non_contacts': true}, bot),
      isFalse,
    );
    expect(matchesChatFolderRules({'include_bots': true}, bot), isTrue);
  });
}
