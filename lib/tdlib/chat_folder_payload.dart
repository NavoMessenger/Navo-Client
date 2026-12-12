//
//  chat_folder_payload.dart
//
//  Shared TDLib chatFolder payload builders for create/edit.
//

import 'package:flutter/material.dart';

import 'json_helpers.dart';

/// Official-style preset folder icon names accepted by TDLib `chatFolderIcon`.
const kChatFolderIconNames = <String>[
  'All',
  'Unread',
  'Unmuted',
  'Bots',
  'Groups',
  'Channels',
  'Private',
  'Custom',
  'Setup',
  'Cat',
  'Crown',
  'Favorite',
  'Flower',
  'Game',
  'Home',
  'Love',
  'Mask',
  'Party',
  'Sport',
  'Study',
  'Trade',
  'Travel',
  'Work',
  'Airplane',
  'Book',
  'Light',
  'Like',
  'Money',
  'Note',
  'Palette',
];

/// Telegram folder accent colors (`color_id`). `-1` means no color.
const kChatFolderColorIds = <int>[-1, 0, 1, 2, 3, 4, 5, 6];

ColorSwatchSpec chatFolderColorSpec(int colorId) {
  switch (colorId) {
    case 0:
      return const ColorSwatchSpec(0xFFE17076, 'Red');
    case 1:
      return const ColorSwatchSpec(0xFFFAA774, 'Orange');
    case 2:
      return const ColorSwatchSpec(0xFFE5CB77, 'Yellow');
    case 3:
      return const ColorSwatchSpec(0xFFA2D48A, 'Green');
    case 4:
      return const ColorSwatchSpec(0xFF7BC4E7, 'LightBlue');
    case 5:
      return const ColorSwatchSpec(0xFF6E8FDE, 'Blue');
    case 6:
      return const ColorSwatchSpec(0xFFB48DDB, 'Violet');
    default:
      return const ColorSwatchSpec(0xFF8E8E93, 'None');
  }
}

class ColorSwatchSpec {
  const ColorSwatchSpec(this.argb, this.label);
  final int argb;
  final String label;
}

/// Maps TDLib `chatFolderIcon.name` to a Material icon for UI chips/tabs.
IconData chatFolderIconData(String? name) {
  switch (name) {
    case 'All':
      return Icons.forum_outlined;
    case 'Unread':
      return Icons.mark_chat_unread_outlined;
    case 'Unmuted':
      return Icons.notifications_active_outlined;
    case 'Bots':
      return Icons.smart_toy_outlined;
    case 'Groups':
      return Icons.groups_outlined;
    case 'Channels':
      return Icons.campaign_outlined;
    case 'Private':
      return Icons.person_outline;
    case 'Custom':
      return Icons.folder_outlined;
    case 'Setup':
      return Icons.settings_outlined;
    case 'Cat':
      return Icons.pets_outlined;
    case 'Crown':
      return Icons.workspace_premium_outlined;
    case 'Favorite':
      return Icons.star_outline;
    case 'Flower':
      return Icons.local_florist_outlined;
    case 'Game':
      return Icons.sports_esports_outlined;
    case 'Home':
      return Icons.home_outlined;
    case 'Love':
      return Icons.favorite_outline;
    case 'Mask':
      return Icons.theater_comedy_outlined;
    case 'Party':
      return Icons.celebration_outlined;
    case 'Sport':
      return Icons.sports_soccer_outlined;
    case 'Study':
      return Icons.school_outlined;
    case 'Trade':
      return Icons.trending_up_outlined;
    case 'Travel':
    case 'Airplane':
      return Icons.flight_outlined;
    case 'Work':
      return Icons.work_outline;
    case 'Book':
      return Icons.menu_book_outlined;
    case 'Light':
      return Icons.lightbulb_outline;
    case 'Like':
      return Icons.thumb_up_outlined;
    case 'Money':
      return Icons.attach_money;
    case 'Note':
      return Icons.sticky_note_2_outlined;
    case 'Palette':
      return Icons.palette_outlined;
    default:
      return Icons.folder_outlined;
  }
}

String chatFolderDisplayTitle(Map<String, dynamic> folder) {
  final name = folder.obj('name');
  final fromName = name?.obj('text')?.str('text')?.trim();
  if (fromName != null && fromName.isNotEmpty) return fromName;
  final title = folder.str('title')?.trim();
  if (title != null && title.isNotEmpty) return title;
  return '';
}

String? chatFolderIconName(Map<String, dynamic> folder) {
  final icon = folder.obj('icon');
  final name = icon?.str('name')?.trim();
  if (name != null && name.isNotEmpty) return name;
  return null;
}

Map<String, dynamic> chatFolderNameObject(String title) => {
  '@type': 'chatFolderName',
  'text': {
    '@type': 'formattedText',
    'text': title,
    'entities': const <Map<String, dynamic>>[],
  },
  'animate_custom_emoji': false,
};

/// Builds a TDLib `chatFolder` object suitable for create/edit.
Map<String, dynamic> buildChatFolderPayload({
  required String title,
  String? iconName,
  int colorId = -1,
  bool isShareable = false,
  List<int> pinnedChatIds = const [],
  required Iterable<int> includedChatIds,
  required Iterable<int> excludedChatIds,
  bool excludeMuted = false,
  bool excludeRead = false,
  bool excludeArchived = false,
  bool includeContacts = false,
  bool includeNonContacts = false,
  bool includeBots = false,
  bool includeGroups = false,
  bool includeChannels = false,
}) {
  final included = includedChatIds.toSet().toList()..sort();
  final excluded = excludedChatIds.toSet().toList()..sort();
  return {
    '@type': 'chatFolder',
    'name': chatFolderNameObject(title),
    if (iconName != null && iconName.isNotEmpty)
      'icon': {'@type': 'chatFolderIcon', 'name': iconName},
    'color_id': colorId,
    'is_shareable': isShareable,
    'pinned_chat_ids': pinnedChatIds,
    'included_chat_ids': included,
    'excluded_chat_ids': excluded,
    'exclude_muted': excludeMuted,
    'exclude_read': excludeRead,
    'exclude_archived': excludeArchived,
    'include_contacts': includeContacts,
    'include_non_contacts': includeNonContacts,
    'include_bots': includeBots,
    'include_groups': includeGroups,
    'include_channels': includeChannels,
  };
}

/// Rebuilds a payload from an existing folder map, overriding chat id sets.
Map<String, dynamic> chatFolderPayloadFromExisting(
  Map<String, dynamic> folder, {
  Set<int>? includedChatIds,
  Set<int>? excludedChatIds,
  String? titleOverride,
  String? iconNameOverride,
  bool clearIcon = false,
  int? colorIdOverride,
  bool? isShareableOverride,
  List<int>? pinnedChatIdsOverride,
  bool? excludeMutedOverride,
  bool? excludeReadOverride,
  bool? excludeArchivedOverride,
  bool? includeContactsOverride,
  bool? includeNonContactsOverride,
  bool? includeBotsOverride,
  bool? includeGroupsOverride,
  bool? includeChannelsOverride,
}) {
  final title = titleOverride ?? chatFolderDisplayTitle(folder);
  final icon = clearIcon
      ? null
      : (iconNameOverride ?? chatFolderIconName(folder));
  return buildChatFolderPayload(
    title: title,
    iconName: icon,
    colorId: colorIdOverride ?? folder.integer('color_id') ?? -1,
    isShareable:
        isShareableOverride ?? folder.boolean('is_shareable') ?? false,
    pinnedChatIds:
        pinnedChatIdsOverride ??
        folder.int64Array('pinned_chat_ids') ??
        const <int>[],
    includedChatIds:
        includedChatIds ?? {...?folder.int64Array('included_chat_ids')},
    excludedChatIds:
        excludedChatIds ?? {...?folder.int64Array('excluded_chat_ids')},
    excludeMuted:
        excludeMutedOverride ?? folder.boolean('exclude_muted') ?? false,
    excludeRead:
        excludeReadOverride ?? folder.boolean('exclude_read') ?? false,
    excludeArchived:
        excludeArchivedOverride ?? folder.boolean('exclude_archived') ?? false,
    includeContacts:
        includeContactsOverride ?? folder.boolean('include_contacts') ?? false,
    includeNonContacts:
        includeNonContactsOverride ??
        folder.boolean('include_non_contacts') ??
        false,
    includeBots: includeBotsOverride ?? folder.boolean('include_bots') ?? false,
    includeGroups:
        includeGroupsOverride ?? folder.boolean('include_groups') ?? false,
    includeChannels:
        includeChannelsOverride ?? folder.boolean('include_channels') ?? false,
  );
}
