//
//  bottom_tab_destinations.dart
//
//  Catalog of bottom-bar shortcut destinations (messages is fixed separately).
//

import 'package:Kelivo/navo/features.dart';
import 'package:flutter/widgets.dart';

import '../ai/ai_assistant_view.dart';
import '../ai/semantic/semantic_search_view.dart';
import '../channels/topic_channels_view.dart';
import '../chats/archived_chats_tab_root.dart';
import '../chats/saved_messages_tab_root.dart';
import '../components/app_icons.dart';
import '../contacts/contacts_view.dart';
import '../l10n/app_localizations.dart';
import '../moments/moments_view.dart';
import '../read_later/read_later_inbox_view.dart';
import '../settings/settings_split_shell.dart';

/// Stable ids persisted in [ThemeController.bottomShortcuts].
abstract final class BottomTabIds {
  static const messages = 'messages';
  static const channels = 'channels';
  static const contacts = 'contacts';
  static const moments = 'moments';
  static const readLater = 'read_later';
  static const aiClient = 'ai_client';
  static const workMemory = 'work_memory';

  /// Legacy id kept for persisted shortcuts; resolves to [workMemory].
  static const aiSearch = 'ai_search';
  static const settings = 'settings';
  static const archived = 'archived';
  static const saved = 'saved';
  static const maxShortcuts = 3;
  static const defaultWide = [channels, readLater, settings];

  /// The canonical order of the static StatefulShellRoute branches.
  ///
  /// This is deliberately independent from [allShortcutIds]: shortcuts are a
  /// user-controlled presentation list, while these entries are permanent
  /// router branches. Never use a shortcut's visible index as a branch index.
  static const branchOrder = <String>[
    messages,
    channels,
    contacts,
    moments,
    readLater,
    workMemory,
    settings,
    archived,
    saved,
    aiClient,
  ];

  static int branchIndexOf(String id) {
    final canonical = id == aiSearch ? workMemory : id;
    return branchOrder.indexOf(canonical);
  }

  static String? branchIdAt(int index) =>
      index >= 0 && index < branchOrder.length ? branchOrder[index] : null;

  static int visibleIndexOf(String activeId, Iterable<String> visibleIds) {
    final canonical = activeId == aiSearch ? workMemory : activeId;
    var index = 0;
    for (final id in visibleIds) {
      if ((id == aiSearch ? workMemory : id) == canonical) return index;
      index++;
    }
    return -1;
  }

  /// Default shortcuts matching pre-customization defaults (contacts + moments).
  static const defaultShortcuts = <String>[contacts, moments];

  static const allShortcutIds = <String>[
    channels,
    contacts,
    moments,
    readLater,
    workMemory,
    settings,
    archived,
    saved,
    if (ClientFeatures.enabled) aiClient,
  ];
}

enum BottomTabDestinationGroup { chat, tools }

class BottomTabDestination {
  const BottomTabDestination({
    required this.id,
    required this.labelKey,
    required this.icon,
    required this.group,
    required this.rootBuilder,
  });

  final String id;
  final String labelKey;
  final AppIconData icon;
  final BottomTabDestinationGroup group;

  /// [onBackToMessages] is set for tools tabs so chrome matches drawer push.
  final Widget Function({
    ValueChanged<Widget>? onOpenDetail,
    VoidCallback? onBackToMessages,
  })
  rootBuilder;

  bool get hidesBottomBar => group == BottomTabDestinationGroup.tools;
}

/// Shortcut destinations available for bottom-bar slots (excludes messages).
abstract final class BottomTabCatalog {
  static final List<BottomTabDestination> all = [
    BottomTabDestination(
      id: BottomTabIds.channels,
      labelKey: AppStringKeys.tabChannels,
      icon: HeroAppIcons.hashtag,
      group: BottomTabDestinationGroup.chat,
      rootBuilder: ({onOpenDetail, onBackToMessages}) =>
          TopicChannelsView(onOpenDetail: onOpenDetail),
    ),
    BottomTabDestination(
      id: BottomTabIds.contacts,
      labelKey: AppStringKeys.tabContacts,
      icon: HeroAppIcons.users,
      group: BottomTabDestinationGroup.chat,
      rootBuilder: ({onOpenDetail, onBackToMessages}) =>
          ContactsView(onOpenDetail: onOpenDetail),
    ),
    BottomTabDestination(
      id: BottomTabIds.moments,
      labelKey: AppStringKeys.tabMoments,
      icon: HeroAppIcons.circleNotch,
      group: BottomTabDestinationGroup.chat,
      rootBuilder: ({onOpenDetail, onBackToMessages}) =>
          MomentsView(onOpenDetail: onOpenDetail),
    ),
    BottomTabDestination(
      id: BottomTabIds.readLater,
      labelKey: AppStringKeys.readLaterTitle,
      icon: HeroAppIcons.clock,
      group: BottomTabDestinationGroup.tools,
      rootBuilder: ({onOpenDetail, onBackToMessages}) => ReadLaterInboxView(
        showBackButton: onBackToMessages != null,
        onBack: onBackToMessages,
        onOpenDetail: onOpenDetail,
      ),
    ),
    if (ClientFeatures.enabled)
      BottomTabDestination(
        id: BottomTabIds.aiClient,
        labelKey: AppStringKeys.aiAssistantTitle,
        icon: HeroAppIcons.wandMagicSparkles,
        group: BottomTabDestinationGroup.tools,
        rootBuilder: ({onOpenDetail, onBackToMessages}) =>
            AiAssistantView(onBack: onBackToMessages),
      ),
    BottomTabDestination(
      id: BottomTabIds.workMemory,
      labelKey: AppStringKeys.semanticSearchTitle,
      icon: HeroAppIcons.flash,
      group: BottomTabDestinationGroup.tools,
      rootBuilder: ({onOpenDetail, onBackToMessages}) => SemanticSearchView(
        showBackButton: onBackToMessages != null,
        onBack: onBackToMessages,
        onOpenDetail: onOpenDetail,
      ),
    ),
    BottomTabDestination(
      id: BottomTabIds.settings,
      labelKey: AppStringKeys.profileSettings,
      icon: HeroAppIcons.gear,
      group: BottomTabDestinationGroup.tools,
      rootBuilder: ({onOpenDetail, onBackToMessages}) => SettingsShell(
        showBackButton: onBackToMessages != null,
        onBack: onBackToMessages,
        onOpenDetail: onOpenDetail == null
            ? null
            : (id, page) => onOpenDetail(page),
      ),
    ),
    BottomTabDestination(
      id: BottomTabIds.archived,
      labelKey: AppStringKeys.archivedChatsGroupAssistant,
      icon: HeroAppIcons.inbox,
      group: BottomTabDestinationGroup.tools,
      rootBuilder: ({onOpenDetail, onBackToMessages}) => ArchivedChatsTabRoot(
        onOpenDetail: onOpenDetail,
        showBackButton: onBackToMessages != null,
        onBack: onBackToMessages,
      ),
    ),
    BottomTabDestination(
      id: BottomTabIds.saved,
      labelKey: AppStringKeys.savedMessagesTitle,
      icon: HeroAppIcons.thumbtack,
      group: BottomTabDestinationGroup.tools,
      rootBuilder: ({onOpenDetail, onBackToMessages}) => SavedMessagesTabRoot(
        showBackButton: onBackToMessages != null,
        onBack: onBackToMessages,
      ),
    ),
  ];

  static final Map<String, BottomTabDestination> byId = {
    for (final d in all) d.id: d,
    // Persist migration: old AI search shortcut → work memory.
    BottomTabIds.aiSearch: all.firstWhere(
      (d) => d.id == BottomTabIds.workMemory,
    ),
  };

  static BottomTabDestination? resolve(String id) => byId[id];

  static bool hidesBottomBar(String id) => resolve(id)?.hidesBottomBar == true;

  static List<String> sanitize(
    Iterable<String> ids, {
    int limit = BottomTabIds.maxShortcuts,
  }) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in ids) {
      final id = raw == BottomTabIds.aiSearch ? BottomTabIds.workMemory : raw;
      if (!byId.containsKey(id)) continue;
      if (!seen.add(id)) continue;
      out.add(id);
      if (out.length >= limit) break;
    }
    return out;
  }
}
