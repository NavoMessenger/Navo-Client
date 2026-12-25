//
//  profile_tab_presence.dart
//
//  Probe which peer-profile tabs have content so empty tabs stay hidden.
//

import '../../community_passport/community_passport_api.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import 'peer_profile_mode.dart';

/// Filters corresponding to [SharedMediaView] embedded tabs.
const _mediaFilters = <PeerProfileTabKind, String>{
  PeerProfileTabKind.media: 'searchMessagesFilterPhotoAndVideo',
  PeerProfileTabKind.files: 'searchMessagesFilterDocument',
  PeerProfileTabKind.links: 'searchMessagesFilterUrl',
  PeerProfileTabKind.voice: 'searchMessagesFilterVoiceAndVideoNote',
  PeerProfileTabKind.music: 'searchMessagesFilterAudio',
  PeerProfileTabKind.polls: 'searchMessagesFilterPoll',
  PeerProfileTabKind.gifs: 'searchMessagesFilterAnimation',
};

Future<int> _messageCount(
  int chatId,
  String filterType, {
  required bool local,
}) async {
  try {
    final res = await TdClient.shared.query({
      '@type': 'getChatMessageCount',
      'chat_id': chatId,
      'topic_id': null,
      'filter': {'@type': filterType},
      'return_local': local,
    });
    return res.integer('count') ?? 0;
  } catch (_) {
    return 0;
  }
}

Future<int> _channelGiftCount(int chatId) async {
  return _receivedGiftCount(
    ownerId: {'@type': 'messageSenderChat', 'chat_id': chatId},
  );
}

Future<int> _userGiftCount(int userId) async {
  if (userId == 0) return 0;
  return _receivedGiftCount(
    ownerId: {'@type': 'messageSenderUser', 'user_id': userId},
  );
}

/// Live check whether [userId] has any received gifts (limit-1 probe).
/// Used by profile pages that must hide an empty gifts tab.
Future<int> probeUserGiftCount(int userId) => _userGiftCount(userId);

/// Collection presence is independent of whether any badge is equipped.
Future<int> probeUserBadgeCount(int userId) async {
  if (userId <= 0) return 0;
  try {
    return (await CommunityPassportApi.passport(userId)).length;
  } catch (_) {
    return 0;
  }
}

Future<int> _receivedGiftCount({required Map<String, dynamic> ownerId}) async {
  try {
    final raw = await TdClient.shared.query({
      '@type': 'getReceivedGifts',
      'business_connection_id': '',
      'owner_id': ownerId,
      'collection_id': 0,
      'exclude_unsaved': false,
      'exclude_saved': false,
      'exclude_unlimited': false,
      'exclude_upgradable': false,
      'exclude_non_upgradable': false,
      'exclude_upgraded': false,
      'exclude_without_colors': false,
      'exclude_hosted': false,
      'sort_by_price': false,
      'offset': '',
      'limit': 1,
    });
    return raw.integer('total_count') ?? raw.int64('total_count') ?? 0;
  } catch (_) {
    return 0;
  }
}

/// Whether the gifts tab must stay visible for a user-mode profile: the
/// server gift count is positive, or the owner has local-only wall gifts
/// (本地试戴/本地礼物墙，仅自己可见) even with zero server gifts.
bool shouldShowUserGiftsTab({
  required bool allowGifts,
  required PeerProfileMode mode,
  required int giftCount,
  required bool hasLocalWallGifts,
}) =>
    allowGifts &&
    mode != PeerProfileMode.channel &&
    mode != PeerProfileMode.group &&
    (giftCount > 0 || hasLocalWallGifts);

/// Returns the set of tab kinds that currently have content.
///
/// Call after [chatId] / full-info fields are known. Empty set ⇒ hide TabBar.
Future<Set<PeerProfileTabKind>> probeProfileTabs({
  required PeerProfileMode mode,
  required int chatId,
  int userId = 0,
  int giftCount = 0,
  int groupsInCommonCount = 0,
  bool canViewMembers = false,
  int memberCount = 0,
  bool allowGifts = false,
  bool allowGroupsInCommon = false,
  bool hasLocalWallGifts = false,
  bool? hasBotPreviews,
}) async {
  if (chatId == 0 && (mode != PeerProfileMode.bot || userId == 0)) return {};

  final candidates = profileTabsFor(
    mode: mode,
    canViewMembers: canViewMembers && memberCount > 0,
    showGifts: allowGifts,
    showGroupsInCommon: allowGroupsInCommon && groupsInCommonCount > 0,
  );

  final present = <PeerProfileTabKind>{};
  if (chatId == 0) {
    if (allowGroupsInCommon && groupsInCommonCount > 0) {
      present.add(PeerProfileTabKind.groupsInCommon);
    }
    if (hasBotPreviews ?? await _hasBotPreviews(userId)) {
      present.add(PeerProfileTabKind.botPreviews);
    }
    return present;
  }

  // Non-media tabs — use ifs (not switch) so gifts never get skipped.
  for (final tab in candidates) {
    final kind = tab.kind;
    if (kind == PeerProfileTabKind.members) {
      if (canViewMembers && memberCount > 0) {
        present.add(PeerProfileTabKind.members);
      }
    } else if (kind == PeerProfileTabKind.groupsInCommon) {
      if (allowGroupsInCommon && groupsInCommonCount > 0) {
        present.add(PeerProfileTabKind.groupsInCommon);
      }
    } else if (kind == PeerProfileTabKind.gifts) {
      if (shouldShowUserGiftsTab(
        allowGifts: allowGifts,
        mode: mode,
        giftCount: giftCount,
        hasLocalWallGifts: hasLocalWallGifts,
      )) {
        // Known from userFullInfo.gift_count; otherwise the live count probe
        // below decides. Local-only wall gifts keep the tab visible for the
        // owner even when the server gift count is 0.
        present.add(PeerProfileTabKind.gifts);
      }
    }
  }

  final mediaKinds = candidates
      .map((t) => t.kind)
      .where(_mediaFilters.containsKey)
      .toList();

  final needChatGiftProbe =
      allowGifts &&
      (mode == PeerProfileMode.channel || mode == PeerProfileMode.group);
  final needUserGiftProbe =
      allowGifts &&
      mode != PeerProfileMode.channel &&
      mode != PeerProfileMode.group &&
      mode != PeerProfileMode.bot &&
      giftCount <= 0 &&
      userId != 0;

  final counts = await Future.wait([
    for (final kind in mediaKinds)
      _messageCount(
        chatId,
        _mediaFilters[kind]!,
        local: mode == PeerProfileMode.secret,
      ),
    if (needChatGiftProbe) _channelGiftCount(chatId),
    if (needUserGiftProbe) _userGiftCount(userId),
  ]);

  for (var i = 0; i < mediaKinds.length; i++) {
    if (counts[i] > 0) present.add(mediaKinds[i]);
  }
  var extra = mediaKinds.length;
  if (needChatGiftProbe) {
    if (extra < counts.length && counts[extra] > 0) {
      present.add(PeerProfileTabKind.gifts);
    }
    extra++;
  }
  if (needUserGiftProbe) {
    if (extra < counts.length && counts[extra] > 0) {
      present.add(PeerProfileTabKind.gifts);
    }
  }

  // These APIs are intentionally probed independently from message-count
  // filters. They are only added after a successful non-empty response; the
  // next full-info update retries transient failures.
  final supplemental = await Future.wait([
    if (candidates.any((t) => t.kind == PeerProfileTabKind.badges))
      probeUserBadgeCount(userId).then((count) => count > 0),
    if (candidates.any((t) => t.kind == PeerProfileTabKind.stories))
      _hasStories(chatId),
    if (candidates.any((t) => t.kind == PeerProfileTabKind.botPreviews))
      hasBotPreviews == null
          ? _hasBotPreviews(userId)
          : Future.value(hasBotPreviews),
    if (candidates.any((t) => t.kind == PeerProfileTabKind.savedMessages))
      _hasSavedMessagesFromChat(
        chatId,
        all: mode == PeerProfileMode.saved || mode == PeerProfileMode.myProfile,
      ),
    if (candidates.any((t) => t.kind == PeerProfileTabKind.similarChannels))
      _hasSimilarChats(chatId),
    if (candidates.any((t) => t.kind == PeerProfileTabKind.similarBots))
      _hasSimilarBots(userId),
  ]);
  var supplementalIndex = 0;
  void addWhenAvailable(PeerProfileTabKind kind) {
    if (!candidates.any((tab) => tab.kind == kind)) return;
    if (supplementalIndex < supplemental.length &&
        supplemental[supplementalIndex]) {
      present.add(kind);
    }
    supplementalIndex++;
  }

  addWhenAvailable(PeerProfileTabKind.badges);
  addWhenAvailable(PeerProfileTabKind.stories);
  addWhenAvailable(PeerProfileTabKind.botPreviews);
  addWhenAvailable(PeerProfileTabKind.savedMessages);
  addWhenAvailable(PeerProfileTabKind.similarChannels);
  addWhenAvailable(PeerProfileTabKind.similarBots);

  return present;
}

Future<bool> _hasStories(int chatId) => _hasAny(
  {
    '@type': 'getChatPostedToChatPageStories',
    'chat_id': chatId,
    'from_story_id': 0,
    'limit': 1,
  },
  keys: const ['stories'],
);

const botPreviewKeys = ['previews', 'media', 'media_previews'];

Future<bool> _hasBotPreviews(int userId) {
  if (userId == 0) return Future.value(false);
  return _hasAny({
    '@type': 'getBotMediaPreviews',
    'bot_user_id': userId,
  }, keys: botPreviewKeys);
}

Future<bool> _hasSimilarChats(int chatId) => _hasAny(
  {'@type': 'getChatSimilarChats', 'chat_id': chatId},
  keys: const ['chat_ids'],
);

Future<bool> _hasSimilarBots(int userId) {
  if (userId == 0) return Future.value(false);
  return _hasAny(
    {'@type': 'getBotSimilarBots', 'bot_user_id': userId},
    keys: const ['user_ids', 'bot_user_ids', 'users'],
  );
}

Future<bool> _hasSavedMessagesFromChat(int chatId, {required bool all}) async {
  final td = TdClient.shared;
  final client = td.requestClientId;
  final index = td.savedTopics(client);
  if (index.fromChat(chatId) != null) return true;
  try {
    if (!index.exhausted && (!all || index.isEmpty)) {
      await td.loadSavedTopics(client);
    }
  } catch (_) {
    // Keep already delivered topics usable offline.
  }
  return td.requestClientId == client &&
      (all ? !index.isEmpty : index.fromChat(chatId) != null);
}

Future<bool> _hasAny(
  Map<String, dynamic> request, {
  required List<String> keys,
}) async {
  try {
    final result = await TdClient.shared.query(request);
    for (final key in keys) {
      if ((result.objects(key) ?? const <Map<String, dynamic>>[]).isNotEmpty) {
        return true;
      }
      if (result.int64Array(key)?.isNotEmpty == true) return true;
      if ((result.integer('total_count') ?? result.integer('count') ?? 0) > 0) {
        return true;
      }
    }
  } catch (_) {}
  return false;
}

/// Keeps [profileTabsFor] order, dropping kinds absent from [present].
List<PeerProfileTabSpec> filterProfileTabs(
  List<PeerProfileTabSpec> tabs,
  Set<PeerProfileTabKind> present,
) => [
  for (final t in tabs)
    if (present.contains(t.kind)) t,
];

/// Membership updates can precede or follow shared-content results.
List<PeerProfileTabSpec> liveChatProfileTabs({
  required PeerProfileMode mode,
  required Set<PeerProfileTabKind> content,
  required bool canViewMembers,
  required int memberCount,
}) {
  final members = canViewMembers && memberCount > 0;
  return filterProfileTabs(
    profileTabsFor(
      mode: mode,
      canViewMembers: members,
      showGifts:
          mode == PeerProfileMode.group || mode == PeerProfileMode.channel,
    ),
    {...content, if (members) PeerProfileTabKind.members},
  );
}
