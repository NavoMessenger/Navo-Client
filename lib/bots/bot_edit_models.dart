//
//  bot_edit_models.dart
//
//  Bot editing aligned with official Telegram Android (ChatEditActivity) and
//  TDLib 1.8.65 (pinned commit a8f21f5): the six owner-editable methods gated
//  by userTypeBot.can_be_edited, plus BotFather deep-link rows for everything
//  else (commands / media previews / settings).
//
//  TDLib facts verified from the pinned 1.8.65 source:
//  - setBotName / setBotInfoShortDescription / setBotInfoDescription /
//    setBotProfilePhoto / toggleBotUsernameIsActive /
//    reorderBotActiveUsernames are the documented owner-editable set
//    ("Can be called only if userTypeBot.can_be_edited == true").
//  - setCommands / setMenuButton are CHECK_IS_BOT()-gated and fail from a
//    user session with "Only bots can use the method".
//  - toggleBotIsAddedToAttachmentMenu / toggleBotCanManageEmojiStatus are
//    user-side actions, not bot editing.
//

import '../monetization/monetization_models.dart';
import '../tdlib/json_helpers.dart';

/// True when the current user owns [user] and TDLib allows editing it.
/// `can_be_edited` lives on the user object itself, so this is available
/// without waiting for `userFullInfo`.
bool botCanBeEdited(Map<String, dynamic>? user) {
  if (user == null) return false;
  final type = user.obj('type');
  if (type == null) return false;
  final typeName = type.type;
  if (typeName != 'userTypeBot' && typeName != 'userTypeRegularBot') {
    return false;
  }
  return type.boolean('can_be_edited') ?? false;
}

/// Combined owner gate: authoritative `can_be_edited` from the user object,
/// with the full-info edit-links heuristic as a redundant fallback.
bool isBotOwnerFor(Map<String, dynamic>? user, Map<String, dynamic>? full) =>
    botCanBeEdited(user) || botInfoHasEditLinks(full?.obj('bot_info'));

/// Active and disabled usernames of a bot, parsed from `user.usernames`.
class BotUsernames {
  const BotUsernames({required this.active, required this.disabled});

  final List<String> active;
  final List<String> disabled;

  /// First active username; the primary one is pinned by TDLib.
  String get primary => active.isNotEmpty ? active.first : '';
}

BotUsernames botUsernames(Map<String, dynamic>? user) {
  final usernames = user?.obj('usernames');
  return BotUsernames(
    active: usernames?.strs('active_usernames') ?? const [],
    disabled: usernames?.strs('disabled_usernames') ?? const [],
  );
}

/// Owner-editable fields read from `userFullInfo.bot_info`.
class BotInfoFields {
  const BotInfoFields({
    this.shortDescription = '',
    this.description = '',
    this.hasMediaPreviews = false,
    this.editCommandsLink,
    this.editDescriptionMediaLink,
    this.editSettingsLink,
  });

  final String shortDescription;
  final String description;
  final bool hasMediaPreviews;

  /// Resolved t.me BotFather deep links (null when absent / unresolvable).
  final String? editCommandsLink;
  final String? editDescriptionMediaLink;
  final String? editSettingsLink;
}

BotInfoFields botInfoFields(Map<String, dynamic>? full) {
  final info = full?.obj('bot_info');
  return BotInfoFields(
    shortDescription: info?.str('short_description') ?? '',
    description: info?.str('description') ?? '',
    hasMediaPreviews: info?.boolean('has_media_previews') ?? false,
    editCommandsLink: _botFatherLink(info?.obj('edit_commands_link')),
    editDescriptionMediaLink: _botFatherLink(
      info?.obj('edit_description_media_link'),
    ),
    editSettingsLink: _botFatherLink(info?.obj('edit_settings_link')),
  );
}

/// Resolves a TDLib internal-link object for BotFather rows into a t.me URL.
/// The botInfo edit links are internalLinkTypeBotStart (bot_username +
/// start_parameter); returns null when unresolvable so callers can construct
/// the canonical `t.me/BotFather?start=...` deep link instead.
String? _botFatherLink(Map<String, dynamic>? link) {
  if (link == null) return null;
  final type = link.type;
  if (type != 'internalLinkTypeBotStart' &&
      type != 'internalLinkTypeBotStartInGroup') {
    return null;
  }
  final username = link.str('bot_username') ?? '';
  final start = link.str('start_parameter') ?? '';
  if (username.isEmpty) return null;
  return start.isEmpty
      ? 'https://t.me/$username'
      : 'https://t.me/$username?start=$start';
}

/// Canonical BotFather deep link (same shape as official Android:
/// `https://t.me/BotFather?start=<username>[-section]`).
String botFatherDeepLink(String? primaryUsername, [String? section]) {
  final start = section == null || section.isEmpty
      ? (primaryUsername ?? '')
      : '${primaryUsername ?? ''}-$section';
  return start.isEmpty
      ? 'https://t.me/BotFather'
      : 'https://t.me/BotFather?start=$start';
}

// ---------------------------------------------------------------------------
// Request builders (pure JSON, unit-testable).
// ---------------------------------------------------------------------------

Map<String, dynamic> botSetNameRequest(
  int botUserId,
  String name, {
  String languageCode = '',
}) => {
  '@type': 'setBotName',
  'bot_user_id': botUserId,
  'language_code': languageCode,
  'name': name,
};

Map<String, dynamic> botSetShortDescriptionRequest(
  int botUserId,
  String shortDescription, {
  String languageCode = '',
}) => {
  '@type': 'setBotInfoShortDescription',
  'bot_user_id': botUserId,
  'language_code': languageCode,
  'short_description': shortDescription,
};

Map<String, dynamic> botSetDescriptionRequest(
  int botUserId,
  String description, {
  String languageCode = '',
}) => {
  '@type': 'setBotInfoDescription',
  'bot_user_id': botUserId,
  'language_code': languageCode,
  'description': description,
};

/// Sets (photoPath / videoPath) or removes (both null) the bot profile photo.
/// TDLib 1.8.65 maps a null InputChatPhoto to `inputPhotoEmpty`, which is the
/// same delete flow official Android uses (`photos.updateProfilePhoto`).
Map<String, dynamic> botSetProfilePhotoRequest(
  int botUserId, {
  String? photoPath,
  String? videoPath,
}) {
  Map<String, dynamic>? photo;
  if (photoPath != null) {
    photo = {
      '@type': 'inputChatPhotoStatic',
      'photo': {'@type': 'inputFileLocal', 'path': photoPath},
    };
  } else if (videoPath != null) {
    photo = {
      '@type': 'inputChatPhotoAnimation',
      'animation': {'@type': 'inputFileLocal', 'path': videoPath},
      'main_frame_timestamp': 0.0,
    };
  }
  return {
    '@type': 'setBotProfilePhoto',
    'bot_user_id': botUserId,
    'photo': photo,
  };
}

Map<String, dynamic> botToggleUsernameRequest(
  int botUserId,
  String username, {
  required bool isActive,
}) => {
  '@type': 'toggleBotUsernameIsActive',
  'bot_user_id': botUserId,
  'username': username,
  'is_active': isActive,
};

Map<String, dynamic> botReorderUsernamesRequest(
  int botUserId,
  List<String> usernames,
) => {
  '@type': 'reorderBotActiveUsernames',
  'bot_user_id': botUserId,
  'usernames': usernames,
};

Map<String, dynamic> botGetNameRequest(
  int botUserId, {
  String languageCode = '',
}) => {
  '@type': 'getBotName',
  'bot_user_id': botUserId,
  'language_code': languageCode,
};

Map<String, dynamic> botGetShortDescriptionRequest(
  int botUserId, {
  String languageCode = '',
}) => {
  '@type': 'getBotInfoShortDescription',
  'bot_user_id': botUserId,
  'language_code': languageCode,
};

Map<String, dynamic> botGetDescriptionRequest(
  int botUserId, {
  String languageCode = '',
}) => {
  '@type': 'getBotInfoDescription',
  'bot_user_id': botUserId,
  'language_code': languageCode,
};

/// Null means that the bot advertises a /privacy command instead of a link.
String? botPrivacyLink(Map<String, dynamic> info) {
  final uri = Uri.tryParse(info.str('privacy_policy_url')?.trim() ?? '');
  if (uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty)
    return uri.toString();
  if (info
          .objects('commands')
          ?.any((command) => command.str('command') == 'privacy') ==
      true)
    return null;
  return 'https://telegram.org/privacy-tpa';
}
