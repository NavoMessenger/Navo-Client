import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/media_send_prepare.dart';
import '../chat/outgoing_media_files.dart';
import '../l10n/app_localizations.dart';
import '../media/telegram_video_export.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'badge_account.dart';
import 'community_badge_engagement.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

enum CommunityBadgeStoryPrivacy { everyone, contacts, closeFriends }

/// postStory returns a temporary story. Only these scoped updates describe
/// the final server outcome for that temporary identifier.
String? communityBadgeStoryOutcome(
  Map<String, dynamic> update,
  int temporaryStoryId, {
  int? posterChatId,
}) {
  if (posterChatId != null) {
    final poster = update.type == 'updateStoryDeleted'
        ? update.int64('story_poster_chat_id')
        : update.obj('story')?.int64('poster_chat_id');
    if (poster != posterChatId) return null;
  }
  if (update.type == 'updateStoryPostSucceeded' &&
      update.int64('old_story_id') == temporaryStoryId) {
    return 'posted';
  }
  if (update.type == 'updateStoryPostFailed' &&
      update.obj('story')?.int64('id') == temporaryStoryId) {
    return switch (update.obj('error_type')?.type) {
      'canPostStoryResultPremiumNeeded' => 'story_premium_required',
      'canPostStoryResultActiveStoryLimitExceeded' => 'story_active_limit',
      'canPostStoryResultWeeklyLimitExceeded' => 'story_weekly_limit',
      'canPostStoryResultMonthlyLimitExceeded' => 'story_monthly_limit',
      _ => 'story_unavailable',
    };
  }
  if (update.type == 'updateStoryDeleted' &&
      update.int64('story_id') == temporaryStoryId) {
    return 'story_unavailable';
  }
  return null;
}

String _oneLine(String value) => value
    .replaceAll(RegExp(r'[\r\n\u0000-\u001F\u007F]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _takeCharacters(String value, int max) {
  if (max <= 0) return '';
  final chars = value.characters;
  return chars.length <= max ? value : chars.take(max).toString().trimRight();
}

String _localized(String key, Map<String, Object?> values, String fallback) {
  final localized = AppStrings.t(key, values);
  if (localized != key) return localized;
  return fallback.replaceAllMapped(
    RegExp(r'\{(\w+)\}'),
    (match) => '${values[match.group(1)] ?? ''}',
  );
}

String buildCommunityBadgeStoryCaption(
  CommunityBadgeClaim claim,
  int maxLength, {
  String? linkOverride,
}) {
  if (claim.campaign.isTargeted || !claim.campaign.isBound) {
    return badgeDistributionCaption(
      claim.campaign,
      personalUrl: claim.proofUrl,
      serial: claim.serialNumber,
      maxLength: maxLength,
    );
  }
  final serial = claim.serialNumber.toString().padLeft(4, '0');
  final badge = _oneLine(claim.campaign.badgeTitle);
  final chat = _oneLine(claim.campaign.chatTitle);
  final link = linkOverride ?? claim.proofUrl;
  final variants = [
    _localized(
      AppStringKeys.communityPassportStoryCaptionFull,
      {'value1': chat, 'value2': badge, 'value3': serial, 'value4': link},
      'I claimed “{value2}” #{value3} from “{value1}”. '
      'Claim your numbered badge: {value4}',
    ),
    _localized(AppStringKeys.communityPassportStoryCaptionCompact, {
      'value1': badge,
      'value2': serial,
      'value3': chat,
      'value4': link,
    }, '“{value1}” #{value2} · From “{value3}”\n{value4}'),
    _localized(AppStringKeys.communityPassportStoryCaptionShort, {
      'value1': badge,
      'value2': serial,
      'value3': link,
    }, '{value1} #{value2}\n{value3}'),
    '#$serial\n$link',
  ];
  for (final value in variants) {
    if (value.characters.length <= maxLength) return value;
  }
  if (link.characters.length >= maxLength) {
    return _takeCharacters(link, maxLength);
  }
  final prefixMax = maxLength - link.characters.length - 1;
  return '${_takeCharacters('#$serial', prefixMax)}\n$link';
}

/// Keep the existing bio intact and prefer a complete link over truncated text.
String? buildCommunityBadgeBio(
  CommunityBadgeClaim claim,
  String existing,
  int maxLength,
) {
  return buildBadgeSignature(
    claim.campaign,
    claim.proofUrl,
    existing,
    maxLength,
  );
}

String? buildBadgeSignature(
  CommunityBadgeCampaign campaign,
  String link,
  String existing,
  int maxLength,
) {
  final shortLink = link.replaceFirst('https://', '');
  if (existing.contains(shortLink)) return existing;
  final title = _oneLine(campaign.badgeTitle);
  final badge = '🏅 $title';

  final variants = ['$badge · $link', link, '$badge · $shortLink', shortLink];
  for (final line in variants) {
    if (existing == line || existing.endsWith(' · $line')) return existing;
    final updated = existing.trim().isEmpty ? line : '$existing · $line';
    if (updated.runes.length <= maxLength) return updated;
  }
  return null;
}

class CommunityBadgeTelegramActions {
  CommunityBadgeTelegramActions._();

  /// Returns once TDLib accepts the upload; delivery remains visible in chat.
  static Future<void> sendClaimCard({
    required int chatId,
    required int slot,
    required int clientId,
    BadgeAccount? account,
    required int userId,
    TelegramVideo? video,
    required Uint8List pngBytes,
    required String caption,
  }) async {
    final td = TdClient.shared;
    void check() {
      if (account == null
          ? !td.isClientActiveForSlot(slot, clientId)
          : !badgeAccountCurrent(account, slot, clientId)) {
        throw const CommunityPassportException('account_changed');
      }
    }

    check();
    final me = await td.queryTo({'@type': 'getMe'}, clientId);
    check();
    if (me.int64('id') != userId) {
      throw const CommunityPassportException('account_changed');
    }
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/navo-badge-card-${DateTime.now().microsecondsSinceEpoch}.${video == null ? 'png' : 'mp4'}',
    );
    if (video == null) {
      await file.writeAsBytes(pngBytes, flush: true);
    } else {
      await video.file.copy(file.path);
    }
    var submitted = false;
    int? pendingId;
    final completed = <int>{};
    StreamSubscription<TdScopedUpdate>? subscription;
    Timer? expiry;
    Future<void> cleanup() async {
      expiry?.cancel();
      await subscription?.cancel();
      try {
        await file.delete();
      } catch (_) {}
    }

    subscription = td.subscribeAll().listen((event) {
      if (event.slot != slot || event.clientId != clientId) return;
      final update = event.update;
      if (update.type != 'updateMessageSendSucceeded' ||
          update.obj('message')?.int64('chat_id') != chatId) {
        return;
      }
      final oldId = update.int64('old_message_id');
      if (oldId == null) return;
      if (pendingId == oldId) {
        unawaited(cleanup());
      } else if (pendingId == null && completed.length < 32) {
        completed.add(oldId);
      }
    });
    // A long offline queue must keep its source file. Stop only this listener
    // after a bounded interval; unconfirmed uploads retain their source.
    expiry = Timer(const Duration(minutes: 30), () {
      unawaited(subscription?.cancel());
    });
    try {
      final content = video != null
          ? <String, dynamic>{
              '@type': 'inputMessageVideo',
              'video': {'@type': 'inputFileLocal', 'path': file.path},
              'duration': video.seconds.ceil(),
              'width': 720,
              'height': 720,
              'supports_streaming': true,
              'caption': {
                '@type': 'formattedText',
                'text': caption,
                'entities': <Object>[],
              },
            }
          : await buildOutgoingPhotoContent(
              file.path,
              caption: {
                '@type': 'formattedText',
                'text': caption,
                'entities': <Object>[],
              },
            );
      check();
      submitted = true;
      final message = await td.queryTo({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'topic_id': null,
        'input_message_content': content,
      }, clientId);
      pendingId = message.int64('id');
      if (message.obj('sending_state') == null ||
          completed.contains(pendingId)) {
        await cleanup();
      }
      check();
    } catch (_) {
      expiry.cancel();
      await subscription.cancel();
      if (!submitted) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  static Future<int> optionLimit(String name, int fallback, {int? clientId}) =>
      _optionLimit(TdClient.shared, name, fallback, clientId: clientId);

  static Future<int> _optionLimit(
    TdClient td,
    String name,
    int fallback, {
    int? clientId,
  }) async {
    try {
      final value = await td.queryTo({
        '@type': 'getOption',
        'name': name,
      }, clientId ?? td.requestClientId);
      return (value.int64('value') ?? fallback).clamp(1, 4096);
    } catch (_) {
      return fallback;
    }
  }

  static Future<({String existing, String updated})> previewCommunityBadgeBio({
    CommunityBadgeClaim? claim,
    CommunityBadgeCampaign? campaign,
    required int userId,
    required int slot,
    required int clientId,
    BadgeAccount? account,
    TdClient? client,
  }) async {
    final td = client ?? TdClient.shared;
    void checkAccount() {
      if (account == null
          ? !td.isClientActiveForSlot(slot, clientId)
          : !badgeAccountCurrent(account, slot, clientId)) {
        throw const CommunityPassportException('account_changed');
      }
    }

    checkAccount();
    final me = await td.queryTo({'@type': 'getMe'}, clientId);
    checkAccount();
    if (me.int64('id') != userId) {
      throw const CommunityPassportException('account_changed');
    }
    final limit = await _optionLimit(
      td,
      'bio_length_max',
      70,
      clientId: clientId,
    );
    checkAccount();
    final full = await td.queryTo(
      {'@type': 'getUserFullInfo', 'user_id': userId},
      clientId,
      refresh: true,
    );
    checkAccount();
    if (full.type != 'userFullInfo') {
      throw const CommunityPassportException('bio_unavailable');
    }
    final existing = full.obj('bio')?.str('text') ?? '';
    final badge = claim?.campaign ?? campaign!;
    final updated = buildBadgeSignature(
      badge,
      claim?.proofUrl ?? badge.claimUrl,
      existing,
      limit,
    );
    if (updated == null) {
      throw const CommunityPassportException('bio_no_space');
    }
    return (existing: existing, updated: updated);
  }

  static Future<void> appendCommunityBadgeToBio({
    CommunityBadgeClaim? claim,
    CommunityBadgeCampaign? campaign,
    Future<bool> Function(String)? confirm,
    String? expectedBio,
    required int userId,
    required int slot,
    required int clientId,
    BadgeAccount? account,
    TdClient? client,
  }) async {
    final td = client ?? TdClient.shared;
    void checkAccount() {
      if (account == null
          ? !td.isClientActiveForSlot(slot, clientId)
          : !badgeAccountCurrent(account, slot, clientId)) {
        throw const CommunityPassportException('account_changed');
      }
    }

    final (:existing, :updated) = await previewCommunityBadgeBio(
      claim: claim,
      campaign: campaign,
      userId: userId,
      slot: slot,
      clientId: clientId,
      account: account,
      client: td,
    );
    checkAccount();
    if (expectedBio != null && updated != expectedBio && updated != existing) {
      throw const CommunityPassportException('bio_changed');
    }
    if (updated != existing) {
      if (confirm != null) {
        if (!await confirm(updated)) return;
        checkAccount();
        final latest = await td.queryTo(
          {'@type': 'getUserFullInfo', 'user_id': userId},
          clientId,
          refresh: true,
        );
        checkAccount();
        if (latest.type != 'userFullInfo' ||
            (latest.obj('bio')?.str('text') ?? '') != existing) {
          throw const CommunityPassportException('bio_changed');
        }
      }
      final result = await td.queryTo({
        '@type': 'setBio',
        'bio': updated,
      }, clientId);
      checkAccount();
      if (result.type != 'ok') {
        throw const CommunityPassportException('bio_unavailable');
      }
    }
  }

  static Future<CommunityBadgeStoryPrivacy> loadStoryPrivacy(int userId) async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString('navo.communityPassport.storyPrivacy.$userId');
    return CommunityBadgeStoryPrivacy.values.firstWhere(
      (value) => value.name == name,
      orElse: () => CommunityBadgeStoryPrivacy.contacts,
    );
  }

  static Future<void> saveStoryPrivacy(
    int userId,
    CommunityBadgeStoryPrivacy privacy,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'navo.communityPassport.storyPrivacy.$userId',
      privacy.name,
    );
  }

  static Map<String, dynamic> _privacy(CommunityBadgeStoryPrivacy value) {
    return switch (value) {
      CommunityBadgeStoryPrivacy.everyone => {
        '@type': 'storyPrivacySettingsEveryone',
        'except_user_ids': <int>[],
      },
      CommunityBadgeStoryPrivacy.contacts => {
        '@type': 'storyPrivacySettingsContacts',
        'except_user_ids': <int>[],
      },
      CommunityBadgeStoryPrivacy.closeFriends => {
        '@type': 'storyPrivacySettingsCloseFriends',
      },
    };
  }

  static Future<void> publishCommunityBadgeStory({
    required Uint8List pngBytes,
    required String caption,
    required CommunityBadgeStoryPrivacy privacy,
    String link = '',
    required int slot,
    required int clientId,
    BadgeAccount? account,
    bool rememberAudience = true,
    int? expectedUserId,
    int? posterChatId,
    TelegramVideo? video,
    int activePeriod = 86400,
    bool protectContent = false,
    bool keepOnProfile = false,
    TdClient? client,
  }) async {
    if (!const [21600, 43200, 86400, 172800].contains(activePeriod) ||
        (pngBytes.isEmpty && video == null)) {
      throw const CommunityPassportException('encode_failed');
    }
    final td = client ?? TdClient.shared;
    void checkAccount() {
      if (account == null
          ? !td.isClientActiveForSlot(slot, clientId)
          : !badgeAccountCurrent(account, slot, clientId)) {
        throw const CommunityPassportException('account_changed');
      }
    }

    checkAccount();
    final me = await td.queryTo({'@type': 'getMe'}, clientId);
    checkAccount();
    final userId = me.int64('id') ?? 0;
    if (userId <= 0 ||
        (expectedUserId != null && userId != expectedUserId) ||
        (account != null && account.userId != userId)) {
      throw const CommunityPassportException('account_changed');
    }
    if (activePeriod != 86400 && me['is_premium'] != true) {
      throw const CommunityPassportException('story_premium_required');
    }
    final saved = posterChatId == null
        ? await td.queryTo({
            '@type': 'createPrivateChat',
            'user_id': userId,
            'force': false,
          }, clientId)
        : null;
    checkAccount();
    if (posterChatId != null && posterChatId >= 0) {
      throw const CommunityPassportException('story_unavailable');
    }
    final savedChatId = posterChatId ?? saved?.int64('id') ?? 0;
    final ability = await td.queryTo({
      '@type': 'canPostStory',
      'chat_id': savedChatId,
    }, clientId);
    checkAccount();
    if (ability.type != 'canPostStoryResultOk') {
      final code = switch (ability.type) {
        'canPostStoryResultPremiumNeeded' => 'story_premium_required',
        'canPostStoryResultBoostNeeded' => 'story_boost_required',
        'canPostStoryResultActiveStoryLimitExceeded' => 'story_active_limit',
        'canPostStoryResultWeeklyLimitExceeded' => 'story_weekly_limit',
        'canPostStoryResultMonthlyLimitExceeded' => 'story_monthly_limit',
        _ => 'story_unavailable',
      };
      throw CommunityPassportException(code);
    }
    var canUseLinkArea = false;
    if (link.startsWith('https://')) {
      try {
        final option = await td.queryTo({
          '@type': 'getOption',
          'name': 'story_link_area_count_max',
        }, clientId);
        canUseLinkArea = (option.int64('value') ?? 0) > 0;
      } catch (_) {}
    }
    checkAccount();
    final dir = await (await OutgoingMediaFiles.root()).createTemp('story-');
    final file = File('${dir.path}/story.${video == null ? 'png' : 'mp4'}');
    OutgoingMediaFiles.register(file.path);
    StreamSubscription<TdScopedUpdate>? subscription;
    final updates = <Map<String, dynamic>>[];
    final outcome = Completer<String>();
    int? temporaryStoryId;
    subscription = td.subscribeAll().listen((event) {
      if (event.slot != slot || event.clientId != clientId) return;
      final id = temporaryStoryId;
      if (id == null) {
        if (event.update.type == 'updateStoryPostSucceeded' ||
            event.update.type == 'updateStoryPostFailed' ||
            event.update.type == 'updateStoryDeleted') {
          updates.add(event.update);
        }
        return;
      }
      final result = communityBadgeStoryOutcome(
        event.update,
        id,
        posterChatId: savedChatId,
      );
      if (result != null && !outcome.isCompleted) outcome.complete(result);
    });
    var submitted = false;
    try {
      if (video == null) {
        await file.writeAsBytes(pngBytes, flush: true);
      } else {
        await video.file.copy(file.path);
      }
      checkAccount();
      await OutgoingMediaFiles.handOffStory(
        file.path,
        slot: slot,
        poster: savedChatId,
      );
      checkAccount();
      // Keep the source file if TDLib accepts the request but its response is
      // delayed or lost; the upload may still be reading it asynchronously.
      submitted = true;
      final temporaryStory = await td.queryTo({
        '@type': 'postStory',
        'chat_id': savedChatId,
        'content': video == null
            ? {
                '@type': 'inputStoryContentPhoto',
                'photo': {'@type': 'inputFileLocal', 'path': file.path},
                'added_sticker_file_ids': <int>[],
              }
            : TelegramVideo(file, video.seconds, video.silent).storyInput,
        'areas': canUseLinkArea
            ? {
                '@type': 'inputStoryAreas',
                'areas': <Object>[
                  {
                    '@type': 'inputStoryArea',
                    'position': {
                      '@type': 'areaPosition',
                      'x_percentage': 50.0,
                      'y_percentage': 87.0,
                      'width_percentage': 78.0,
                      'height_percentage': 12.0,
                      'rotation_angle': 0.0,
                      'corner_radius_percentage': 18.0,
                    },
                    'type': {'@type': 'inputStoryAreaTypeLink', 'url': link},
                  },
                ],
              }
            : null,
        'caption': {
          '@type': 'formattedText',
          'text': caption,
          'entities': <Object>[],
        },
        'privacy_settings': _privacy(privacy),
        'album_ids': <int>[],
        'active_period': activePeriod,
        'from_story_full_id': null,
        'is_posted_to_chat_page': keepOnProfile,
        'protect_content': protectContent,
      }, clientId);
      final id = temporaryStory.int64('id');
      if (id == null || temporaryStory.int64('poster_chat_id') != savedChatId) {
        throw const CommunityPassportException('story_pending');
      }
      // Preserve ownership on the original slot even if the UI changed accounts.
      temporaryStoryId = id;
      for (final update in updates) {
        final result = communityBadgeStoryOutcome(
          update,
          id,
          posterChatId: savedChatId,
        );
        if (result != null && !outcome.isCompleted) outcome.complete(result);
      }
      await OutgoingMediaFiles.bindStory(file.path, id);
      checkAccount();
      final result = await outcome.future.timeout(
        const Duration(seconds: 120),
        onTimeout: () => 'story_pending',
      );
      checkAccount();
      if (result != 'posted') throw CommunityPassportException(result);
      try {
        if (rememberAudience) await saveStoryPrivacy(userId, privacy);
      } catch (_) {
        // The story was confirmed even if saving the preference failed.
      }
    } on TimeoutException {
      throw const CommunityPassportException('story_pending');
    } on TdError catch (e) {
      if (e.code < 400 || e.code == 408 || e.code >= 500) {
        throw const CommunityPassportException('story_pending');
      }
      submitted = false;
      rethrow;
    } finally {
      await subscription.cancel();
      // An early terminal update may precede the temporary ID. For timeouts
      // the application-wide listener retains ownership across route exits.
      if (!submitted || outcome.isCompleted) {
        await OutgoingMediaFiles.release(file.path);
      }
    }
  }

  @Deprecated('Use publishCommunityBadgeStory')
  static Future<void> publishStory({
    required Uint8List pngBytes,
    required String caption,
    required CommunityBadgeStoryPrivacy privacy,
    String link = '',
  }) => publishCommunityBadgeStory(
    pngBytes: pngBytes,
    caption: caption,
    privacy: privacy,
    link: link,
    slot: TdClient.shared.activeSlot,
    clientId: TdClient.shared.requestClientId,
  );
}
