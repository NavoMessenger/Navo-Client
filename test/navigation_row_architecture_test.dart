import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AI opens the shared shortcut sheet from the host page', () {
    final host = File('lib/ai/ai_assistant_view.dart').readAsStringSync();
    expect(host, contains('AiClientShortcuts('));
    expect(host, isNot(contains('HeroAppIcons.chevronRight')));
  });

  test('migrated navigation surfaces use the shared disclosure row', () {
    const paths = <String>[
      'lib/ai/client/shortcuts.dart',
      'lib/boost/my_boosts_view.dart',
      'lib/bots/bot_edit_view.dart',
      'lib/chat/channel_management_view.dart',
      'lib/chat/group_management_view.dart',
      'lib/moments/moments_view.dart',
      'lib/profile/profile_view.dart',
      'lib/settings/about_view.dart',
      'lib/settings/account_backup_view.dart',
      'lib/settings/appearance_display.dart',
      'lib/settings/appearance_font.dart',
      'lib/settings/edit_profile_view.dart',
      'lib/settings/general_settings_view.dart',
      'lib/settings/language_settings_view.dart',
      'lib/settings/privacy_rule_editor.dart',
      'lib/settings/privacy_security_view.dart',
      'lib/settings/settings_view.dart',
      'lib/settings/translation_settings_view.dart',
    ];

    for (final path in paths) {
      final source = File(path).readAsStringSync();
      expect(
        source.contains('NavigationRow(') || source.contains('SettingsRow('),
        isTrue,
        reason: '$path must use the shared navigation-row contract',
      );
      expect(
        source,
        isNot(contains('HeroAppIcons.chevronRight')),
        reason: '$path must not render a private right chevron',
      );
    }
  });

  test('bot edit owner and BotFather entries remain shared disclosures', () {
    final source = File('lib/bots/bot_edit_view.dart').readAsStringSync();
    for (final key in <String>[
      'AppStringKeys.ownerAdsTitle',
      'AppStringKeys.botEditCommands',
      'AppStringKeys.botEditBotFatherSettings',
    ]) {
      expect(source, contains(key));
    }
    expect(
      RegExp(r'\bSettingsRow\(').allMatches(source).length,
      greaterThan(2),
    );
  });
}
