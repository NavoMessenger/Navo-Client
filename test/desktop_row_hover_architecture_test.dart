import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shared rows own the single desktop hover geometry', () {
    final desktop = File('lib/components/desktop.dart').readAsStringSync();
    expect(desktop, contains('abstract final class DesktopRowStyle'));
    expect(desktop, contains('Radius.circular(AppRadius.control)'));
    expect(desktop, contains('const DesktopClickable.row({'));
    expect(desktop, contains('borderRadius = DesktopRowStyle.borderRadius'));

    final shared = File('lib/components/ui_components.dart').readAsStringSync();
    expect(
      RegExp(r'DesktopClickable\.row\(').allMatches(shared).length,
      greaterThanOrEqualTo(2),
    );
    expect(shared, contains('shape: DesktopRowStyle.shape'));
  });

  test('screenshot entry points use the shared row boundary', () {
    final chat = File('lib/chats/chat_row_view.dart').readAsStringSync();
    expect(chat, contains('borderRadius: DesktopRowStyle.borderRadius'));

    final contacts = File('lib/contacts/contacts_view.dart').readAsStringSync();
    expect(
      RegExp(r'DesktopClickable\.row\(').allMatches(contacts).length,
      greaterThanOrEqualTo(2),
    );

    final proxy = File('lib/settings/proxy_view.dart').readAsStringSync();
    expect(
      RegExp(r'DesktopClickable\.row\(').allMatches(proxy).length,
      greaterThanOrEqualTo(3),
    );
    expect(
      RegExp(
        r'borderRadius: DesktopRowStyle\.borderRadius',
      ).allMatches(proxy).length,
      greaterThanOrEqualTo(2),
    );
  });

  test('search member profile and download rows use shared row styles', () {
    const rowConstructorPaths = <String>[
      'lib/chats/search_view.dart',
      'lib/chat/hashtag_search_view.dart',
      'lib/contacts/add_people_view.dart',
      'lib/profile/peer_profile/profile_info_rows.dart',
      'lib/settings/download_list_tiles.dart',
    ];
    for (final path in rowConstructorPaths) {
      expect(
        File(path).readAsStringSync(),
        contains('DesktopClickable.row('),
        reason: '$path must use the full-row clickable contract',
      );
    }

    const listTilePaths = <String>[
      'lib/ai/semantic/semantic_search_view.dart',
      'lib/chat/channel_management_view.dart',
      'lib/chat/channel_invite_links_view.dart',
      'lib/chat/chat_admins_view.dart',
      'lib/chat/channel_banned_users_view.dart',
      'lib/profile/peer_profile/groups_in_common_tab.dart',
      'lib/profile/peer_profile/similar_channels_tab.dart',
      'lib/settings/chat_folder_editor_view.dart',
      'lib/settings/personal_channel_picker_view.dart',
    ];
    for (final path in listTilePaths) {
      expect(
        File(path).readAsStringSync(),
        contains('shape: DesktopRowStyle.shape'),
        reason: '$path must shape interactive ListTile rows',
      );
    }
  });
}
