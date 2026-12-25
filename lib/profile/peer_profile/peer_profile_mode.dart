//
//  peer_profile_mode.dart
//
//  Telegram-style profile modes and action/tab configuration.
//

import 'package:navo/l10n/app_localizations.dart';

import '../../components/app_icons.dart';

enum PeerProfileMode { user, bot, group, channel, myProfile }

enum ProfileActionKind {
  message,
  dmMessage,
  mute,
  unmute,
  call,
  video,
  gift,
  share,
  stop,
  unblock,
  botPrivacy,
  search,
  block,
  join,
  leave,
  report,
  discuss,
  boost,
  voiceChat,
  setPhoto,
  editInfo,
  editUsername,
  settings,
  more,
  secretChat,
  qrCode,
  addToGroupOrChannel,
  openApp,
  similarChannels,
  promote,
  refreshListing,
}

enum PeerProfileTabKind {
  badges,
  stories,
  botPreviews,
  members,
  media,
  savedMessages,
  files,
  links,
  voice,
  music,
  polls,
  gifs,
  groupsInCommon,
  gifts,
  similarChannels,
  similarBots,
}

class ProfileActionSpec {
  const ProfileActionSpec({
    required this.kind,
    required this.labelKey,
    required this.icon,
    this.destructive = false,
  });

  final ProfileActionKind kind;
  final String labelKey;
  final AppIconData icon;
  final bool destructive;
}

class PeerProfileTabSpec {
  const PeerProfileTabSpec({required this.kind, required this.labelKey});

  final PeerProfileTabKind kind;
  final String labelKey;
}

/// Primary bar: at most 4 slots, last is usually [ProfileActionKind.more].
class ProfileActionLayout {
  const ProfileActionLayout({required this.primary, this.overflow = const []});

  final List<ProfileActionSpec> primary;
  final List<ProfileActionSpec> overflow;
}

/// Builds official-style primary + overflow actions (max 4 primary).
ProfileActionLayout profileActionLayoutFor({
  required PeerProfileMode mode,
  required bool isMember,
  required bool isMuted,
  bool isBlocked = false,
  bool canCall = false,
  bool canVideoCall = false,
  bool canGift = false,
  bool hasDiscuss = false,
  bool canBoost = false,
  bool canVoiceChat = false,
  bool canJoinGroups = false,
  bool hasSimilarChannels = false,
  bool canPromote = false,
  bool canRefreshListing = false,
  bool canDm = false,
}) {
  final mute = isMuted
      ? _action(ProfileActionKind.unmute)
      : _action(ProfileActionKind.mute);
  final more = _action(ProfileActionKind.more);
  // 已收录时入口变为「刷新资料」，未收录保持「推广」。
  final promoteAction = canRefreshListing
      ? _action(ProfileActionKind.refreshListing)
      : _action(ProfileActionKind.promote);

  switch (mode) {
    case PeerProfileMode.user:
      {
        final overflow = <ProfileActionSpec>[
          mute,
          if (canGift) _action(ProfileActionKind.gift),
          _action(ProfileActionKind.secretChat),
          _action(ProfileActionKind.share),
          _action(ProfileActionKind.report, destructive: true),
          _action(ProfileActionKind.block, destructive: true),
        ];
        if (canCall && canVideoCall) {
          return ProfileActionLayout(
            primary: [
              _action(ProfileActionKind.message),
              _action(ProfileActionKind.call),
              _action(ProfileActionKind.video),
              more,
            ],
            overflow: overflow,
          );
        }
        if (canCall) {
          return ProfileActionLayout(
            primary: [
              _action(ProfileActionKind.message),
              _action(ProfileActionKind.call),
              mute,
              more,
            ],
            overflow: [
              if (canGift) _action(ProfileActionKind.gift),
              _action(ProfileActionKind.secretChat),
              _action(ProfileActionKind.share),
              _action(ProfileActionKind.report, destructive: true),
              _action(ProfileActionKind.block, destructive: true),
            ],
          );
        }
        return ProfileActionLayout(
          primary: [
            _action(ProfileActionKind.message),
            mute,
            if (canGift)
              _action(ProfileActionKind.gift)
            else
              _action(ProfileActionKind.share),
            more,
          ],
          overflow: [
            _action(ProfileActionKind.secretChat),
            if (canGift) _action(ProfileActionKind.share),
            _action(ProfileActionKind.report, destructive: true),
            _action(ProfileActionKind.block, destructive: true),
          ],
        );
      }
    case PeerProfileMode.bot:
      return ProfileActionLayout(
        primary: [
          mute,
          _action(ProfileActionKind.search),
          if (isBlocked)
            _action(ProfileActionKind.unblock)
          else
            _action(ProfileActionKind.stop, destructive: true),
          more,
        ],
        overflow: [
          _action(ProfileActionKind.message),
          if (canJoinGroups) _action(ProfileActionKind.addToGroupOrChannel),
          _action(ProfileActionKind.share),
          if (canPromote) promoteAction,
          _action(ProfileActionKind.botPrivacy),
          _action(ProfileActionKind.report, destructive: true),
        ],
      );
    case PeerProfileMode.group:
      if (!isMember) {
        return ProfileActionLayout(
          primary: [
            _action(ProfileActionKind.join),
            mute,
            _action(ProfileActionKind.report, destructive: true),
            more,
          ],
          overflow: [
            if (canGift) _action(ProfileActionKind.gift),
            _action(ProfileActionKind.share),
            _action(ProfileActionKind.qrCode),
          ],
        );
      }
      return ProfileActionLayout(
        primary: [
          _action(ProfileActionKind.message),
          mute,
          if (canPromote)
            promoteAction
          else if (hasDiscuss)
            _action(ProfileActionKind.discuss)
          else
            _action(ProfileActionKind.share),
          more,
        ],
        overflow: [
          if (canBoost) _action(ProfileActionKind.boost),
          if (canGift) _action(ProfileActionKind.gift),
          if (hasDiscuss) _action(ProfileActionKind.share),
          if (canPromote && hasDiscuss) _action(ProfileActionKind.discuss),
          _action(ProfileActionKind.qrCode),
          _action(ProfileActionKind.leave, destructive: true),
          _action(ProfileActionKind.report, destructive: true),
        ],
      );
    case PeerProfileMode.channel:
      if (!isMember) {
        return ProfileActionLayout(
          primary: [
            if (canDm) _action(ProfileActionKind.dmMessage),
            _action(ProfileActionKind.join),
            mute,
            if (!canDm) _action(ProfileActionKind.report, destructive: true),
            more,
          ],
          overflow: [
            if (canDm) _action(ProfileActionKind.report, destructive: true),
            if (canGift) _action(ProfileActionKind.gift),
            _action(ProfileActionKind.share),
            _action(ProfileActionKind.qrCode),
          ],
        );
      }
      final channelOverflow = <ProfileActionSpec>[
        if (canPromote) _action(ProfileActionKind.share),
        if (hasDiscuss) _action(ProfileActionKind.discuss),
        if (canBoost) _action(ProfileActionKind.boost),
        if (canGift) _action(ProfileActionKind.gift),
        if (hasSimilarChannels) _action(ProfileActionKind.similarChannels),
        _action(ProfileActionKind.qrCode),
        _action(ProfileActionKind.leave, destructive: true),
        _action(ProfileActionKind.report, destructive: true),
      ];
      return ProfileActionLayout(
        primary: [
          if (canDm) _action(ProfileActionKind.dmMessage),
          mute,
          if (canDm)
            (canPromote ? promoteAction : _action(ProfileActionKind.share))
          else if (canPromote)
            promoteAction
          else
            _action(ProfileActionKind.share),
          more,
        ],
        overflow: channelOverflow,
      );
    case PeerProfileMode.myProfile:
      return const ProfileActionLayout(primary: []);
  }
}

/// Legacy helper kept for call sites that only need primary actions.
List<ProfileActionSpec> profileActionsFor({
  required PeerProfileMode mode,
  required bool isMember,
  required bool isMuted,
  bool canCall = false,
  bool canVideoCall = false,
  bool canGift = false,
  bool hasDiscuss = false,
  bool canBoost = false,
  bool canVoiceChat = false,
}) => profileActionLayoutFor(
  mode: mode,
  isMember: isMember,
  isMuted: isMuted,
  canCall: canCall,
  canVideoCall: canVideoCall,
  canGift: canGift,
  hasDiscuss: hasDiscuss,
  canBoost: canBoost,
  canVoiceChat: canVoiceChat,
).primary;

/// Official tab order by peer type (DM / channel / group).
List<PeerProfileTabSpec> profileTabsFor({
  required PeerProfileMode mode,
  bool canViewMembers = false,
  bool showGifts = false,
  bool showGroupsInCommon = false,
}) {
  const media = PeerProfileTabSpec(
    kind: PeerProfileTabKind.media,
    labelKey: AppStringKeys.peerProfileTabMedia,
  );
  const files = PeerProfileTabSpec(
    kind: PeerProfileTabKind.files,
    labelKey: AppStringKeys.peerProfileTabFiles,
  );
  const links = PeerProfileTabSpec(
    kind: PeerProfileTabKind.links,
    labelKey: AppStringKeys.peerProfileTabLinks,
  );
  const voice = PeerProfileTabSpec(
    kind: PeerProfileTabKind.voice,
    labelKey: AppStringKeys.peerProfileTabVoice,
  );
  const music = PeerProfileTabSpec(
    kind: PeerProfileTabKind.music,
    labelKey: AppStringKeys.peerProfileTabMusic,
  );
  const gifs = PeerProfileTabSpec(
    kind: PeerProfileTabKind.gifs,
    labelKey: AppStringKeys.peerProfileTabGifs,
  );
  const gifts = PeerProfileTabSpec(
    kind: PeerProfileTabKind.gifts,
    labelKey: AppStringKeys.peerProfileTabGifts,
  );
  const groups = PeerProfileTabSpec(
    kind: PeerProfileTabKind.groupsInCommon,
    labelKey: AppStringKeys.peerProfileTabGroupsInCommon,
  );
  const members = PeerProfileTabSpec(
    kind: PeerProfileTabKind.members,
    labelKey: AppStringKeys.peerProfileTabMembers,
  );
  const stories = PeerProfileTabSpec(
    kind: PeerProfileTabKind.stories,
    labelKey: AppStringKeys.peerProfileTabStories,
  );
  const botPreviews = PeerProfileTabSpec(
    kind: PeerProfileTabKind.botPreviews,
    labelKey: AppStringKeys.peerProfileTabBotPreviews,
  );
  const savedMessages = PeerProfileTabSpec(
    kind: PeerProfileTabKind.savedMessages,
    labelKey: AppStringKeys.peerProfileTabSavedMessages,
  );
  const polls = PeerProfileTabSpec(
    kind: PeerProfileTabKind.polls,
    labelKey: AppStringKeys.peerProfileTabPolls,
  );
  const similarChannels = PeerProfileTabSpec(
    kind: PeerProfileTabKind.similarChannels,
    labelKey: AppStringKeys.peerProfileTabSimilarChannels,
  );
  const similarBots = PeerProfileTabSpec(
    kind: PeerProfileTabKind.similarBots,
    labelKey: AppStringKeys.peerProfileTabSimilarBots,
  );

  switch (mode) {
    // Official shared superset. Presence probing removes empty entries.
    case PeerProfileMode.user:
    case PeerProfileMode.myProfile:
      return [
        const PeerProfileTabSpec(
          kind: PeerProfileTabKind.badges,
          labelKey: AppStringKeys.peerProfileTabBadges,
        ),
        stories,
        if (showGifts) gifts,
        media,
        savedMessages,
        files,
        links,
        music,
        polls,
        voice,
        gifs,
        if (showGroupsInCommon) groups,
      ];
    // Bots intentionally have no gifts wall, but otherwise expose the same
    // shared-content capabilities plus previews and similar bots.
    case PeerProfileMode.bot:
      return [
        botPreviews,
        media,
        if (showGroupsInCommon) groups,
        stories,
        savedMessages,
        files,
        links,
        music,
        polls,
        voice,
        gifs,
        similarBots,
      ];
    case PeerProfileMode.channel:
      return [
        stories,
        if (canViewMembers) members,
        if (showGifts) gifts,
        media,
        savedMessages,
        files,
        links,
        music,
        polls,
        voice,
        gifs,
        similarChannels,
      ];
    case PeerProfileMode.group:
      return [
        stories,
        if (canViewMembers) members,
        if (showGifts) gifts,
        media,
        savedMessages,
        files,
        links,
        music,
        polls,
        voice,
        gifs,
      ];
  }
}

/// TDLib's server-selected primary profile tab. Unknown/new values deliberately
/// leave the local official order untouched so a schema rollout cannot break
/// the profile header.
List<PeerProfileTabSpec> prioritizeProfileTab(
  List<PeerProfileTabSpec> tabs,
  String? serverTabType,
) {
  final kind = switch (serverTabType) {
    'profileTabPosts' || 'profileTabStories' => PeerProfileTabKind.stories,
    'profileTabGifts' => PeerProfileTabKind.gifts,
    'profileTabMedia' => PeerProfileTabKind.media,
    'profileTabFiles' => PeerProfileTabKind.files,
    'profileTabLinks' => PeerProfileTabKind.links,
    'profileTabMusic' => PeerProfileTabKind.music,
    'profileTabVoice' ||
    'profileTabVoiceAndVideoMessages' => PeerProfileTabKind.voice,
    'profileTabGifs' => PeerProfileTabKind.gifs,
    _ => null,
  };
  if (tabs.any((tab) => tab.kind == PeerProfileTabKind.badges)) {
    final badges = tabs.firstWhere(
      (tab) => tab.kind == PeerProfileTabKind.badges,
    );
    return [
      badges,
      ...prioritizeProfileTab(
        tabs.where((tab) => tab.kind != PeerProfileTabKind.badges).toList(),
        serverTabType,
      ),
    ];
  }
  if (kind == null) return tabs;
  final index = tabs.indexWhere((tab) => tab.kind == kind);
  if (index <= 0) return tabs;
  return [tabs[index], ...tabs.take(index), ...tabs.skip(index + 1)];
}

ProfileActionSpec _action(ProfileActionKind kind, {bool destructive = false}) {
  return ProfileActionSpec(
    kind: kind,
    labelKey: _label(kind),
    icon: _icon(kind),
    destructive: destructive,
  );
}

String _label(ProfileActionKind kind) => switch (kind) {
  ProfileActionKind.message => AppStringKeys.peerProfileActionMessage,
  ProfileActionKind.dmMessage => AppStringKeys.peerProfileActionDmMessage,
  ProfileActionKind.mute => AppStringKeys.peerProfileActionMute,
  ProfileActionKind.unmute => AppStringKeys.peerProfileActionUnmute,
  ProfileActionKind.call => AppStringKeys.peerProfileActionCall,
  ProfileActionKind.video => AppStringKeys.peerProfileActionVideo,
  ProfileActionKind.gift => AppStringKeys.peerProfileActionGift,
  ProfileActionKind.share => AppStringKeys.peerProfileActionShare,
  ProfileActionKind.botPrivacy => AppStringKeys.aboutPrivacyPolicy,
  ProfileActionKind.search => AppStringKeys.composerPickerSearch,
  ProfileActionKind.unblock => AppStringKeys.chatUnblockUser,
  ProfileActionKind.stop => AppStringKeys.peerProfileBlockBot,
  ProfileActionKind.block => AppStringKeys.peerProfileActionBlock,
  ProfileActionKind.join => AppStringKeys.peerProfileActionJoin,
  ProfileActionKind.leave => AppStringKeys.peerProfileActionLeave,
  ProfileActionKind.report => AppStringKeys.peerProfileActionReport,
  ProfileActionKind.discuss => AppStringKeys.peerProfileActionDiscuss,
  ProfileActionKind.boost => AppStringKeys.peerProfileActionBoost,
  ProfileActionKind.voiceChat => AppStringKeys.peerProfileActionVoiceChat,
  ProfileActionKind.setPhoto => AppStringKeys.peerProfileActionSetPhoto,
  ProfileActionKind.editInfo => AppStringKeys.peerProfileActionEditInfo,
  ProfileActionKind.editUsername => AppStringKeys.peerProfileActionEditUsername,
  ProfileActionKind.settings => AppStringKeys.peerProfileActionSettings,
  ProfileActionKind.more => AppStringKeys.peerProfileActionMore,
  ProfileActionKind.secretChat => AppStringKeys.secretChatTitle,
  ProfileActionKind.qrCode => AppStringKeys.peerProfileActionQr,
  ProfileActionKind.addToGroupOrChannel =>
    AppStringKeys.peerProfileActionAddToGroupOrChannel,
  ProfileActionKind.openApp => AppStringKeys.peerProfileActionOpenApp,
  ProfileActionKind.similarChannels =>
    AppStringKeys.peerProfileActionSimilarChannels,
  ProfileActionKind.promote => AppStringKeys.peerProfileActionPromote,
  ProfileActionKind.refreshListing =>
    AppStringKeys.peerProfileActionRefreshListing,
};

AppIconData _icon(ProfileActionKind kind) => switch (kind) {
  ProfileActionKind.message => HeroAppIcons.message,
  ProfileActionKind.dmMessage => HeroAppIcons.message,
  ProfileActionKind.mute => HeroAppIcons.bellSlash,
  ProfileActionKind.unmute => HeroAppIcons.bell,
  ProfileActionKind.call => HeroAppIcons.phone,
  ProfileActionKind.video => HeroAppIcons.video,
  ProfileActionKind.gift => HeroAppIcons.heart,
  ProfileActionKind.share => HeroAppIcons.share,
  ProfileActionKind.botPrivacy => HeroAppIcons.lock,
  ProfileActionKind.search => HeroAppIcons.magnifyingGlass,
  ProfileActionKind.unblock => HeroAppIcons.check,
  ProfileActionKind.stop => HeroAppIcons.ban,
  ProfileActionKind.block => HeroAppIcons.ban,
  ProfileActionKind.join => HeroAppIcons.userPlus,
  ProfileActionKind.leave => HeroAppIcons.rightFromBracket,
  ProfileActionKind.report => HeroAppIcons.triangleExclamation,
  ProfileActionKind.discuss => HeroAppIcons.comments,
  ProfileActionKind.boost => HeroAppIcons.flash,
  ProfileActionKind.voiceChat => HeroAppIcons.microphone,
  ProfileActionKind.setPhoto => HeroAppIcons.camera,
  ProfileActionKind.editInfo => HeroAppIcons.pen,
  ProfileActionKind.editUsername => HeroAppIcons.at,
  ProfileActionKind.settings => HeroAppIcons.gear,
  ProfileActionKind.more => HeroAppIcons.ellipsis,
  ProfileActionKind.secretChat => HeroAppIcons.lock,
  ProfileActionKind.qrCode => HeroAppIcons.qrcode,
  ProfileActionKind.addToGroupOrChannel => HeroAppIcons.userPlus,
  ProfileActionKind.openApp => HeroAppIcons.flash,
  ProfileActionKind.similarChannels => HeroAppIcons.comments,
  ProfileActionKind.promote => HeroAppIcons.towerBroadcast,
  ProfileActionKind.refreshListing => HeroAppIcons.towerBroadcast,
};
