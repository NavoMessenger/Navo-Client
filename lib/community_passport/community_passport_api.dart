import 'dart:async';
import 'dart:typed_data';

import '../resource/owner_session_store.dart';
import '../resource/resource_api.dart';
import '../resource/resource_controller.dart';
import 'community_badge_models.dart';

class CommunityPassportException implements Exception {
  const CommunityPassportException(this.code);
  final String code;

  @override
  String toString() => code;
}

class CommunityPassportApi {
  CommunityPassportApi._();

  static Future<CommunityBadgePage> communityCampaigns({
    required int chatId,
    required int viewerTgUserId,
    String? cursor,
  }) async {
    String? accessToken;
    try {
      if (viewerTgUserId > 0) {
        accessToken = await OwnerSessionStore.token(viewerTgUserId);
      }
    } catch (_) {
      /* Public catalogue remains available before identity binding. */
    }
    Future<Object?> request(String? token) =>
        ResourceApi.callFunction('community-badge-ai/community-campaigns', {
          'chat_id': chatId,
          'tg_user_id': token == null ? 0 : viewerTgUserId,
          'cursor': cursor,
          'limit': 20,
        }, accessToken: token);
    Object? raw;
    try {
      raw = await request(accessToken);
    } on StateError catch (error) {
      if (accessToken == null || error.message != 'identity_required') rethrow;
      raw = await request(null);
    }
    if (raw is! Map || raw['ok'] != true || raw['data'] is! List) {
      throw const CommunityPassportException('invalid_response');
    }
    return CommunityBadgePage(
      items: [
        for (final row in raw['data'] as List)
          if (row is Map)
            CommunityBadgeCampaign.fromJson(Map<String, dynamic>.from(row)),
      ],
      nextCursor: raw['next_cursor'] as String?,
      identityVerified: raw['identity_verified'] == true,
    );
  }

  static Future<Map<String, dynamic>> metrics(
    String campaignId,
    int ownerId,
  ) async {
    return _resultMap(
      await _studioCall('metrics', ownerId, {
        'campaign_id': campaignId,
        'tg_user_id': ownerId,
      }),
    );
  }

  /// Best effort analytics never delay a user action or use Telegram identity.
  static Future<void> recordEvent(String token, String event) async {
    final visitor = ResourceApi.deviceId;
    if (visitor == null) return;
    try {
      await ResourceApi.callRpc('record_community_badge_event', {
        'p_token': token,
        'p_visitor_id': visitor,
        'p_event': event,
      });
    } catch (_) {
      /* Analytics are optional. */
    }
  }

  static Future<Map<String, dynamic>> grant(
    CommunityBadgeCampaign campaign,
    int ownerId,
    List<int> recipients,
  ) async => _resultMap(
    await _studioCall('grant', ownerId, {
      'campaign_id': campaign.id,
      'tg_user_id': ownerId,
      'recipients': recipients,
    }),
  );

  static Future<List<Map<String, dynamic>>> grants(
    CommunityBadgeCampaign campaign,
    int ownerId,
  ) async {
    final raw = await _studioCall('grants', ownerId, {
      'campaign_id': campaign.id,
      'tg_user_id': ownerId,
    });
    if (raw is! Map || raw['ok'] != true || raw['data'] is! List) {
      throw const CommunityPassportException('invalid_response');
    }
    return [
      for (final row in raw['data'] as List)
        if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  static Future<void> checkRecipient(String token, int userId) async {
    _resultMap(
      await _studioCall('targeted-status', userId, {
        'token': token,
        'tg_user_id': userId,
      }),
    );
  }

  static Future<void> revokeGrant(
    CommunityBadgeCampaign campaign,
    int ownerId,
    int recipient,
  ) async {
    _resultMap(
      await _studioCall('grant-revoke', ownerId, {
        'campaign_id': campaign.id,
        'tg_user_id': ownerId,
        'recipient': recipient,
      }),
    );
  }

  static Future<CommunityBadgeCampaign> preview(String token) async {
    final raw = await ResourceApi.callRpc('get_community_badge_preview', {
      'p_token': token,
    });
    final campaign = _campaign(raw);
    unawaited(recordEvent(campaign.publicToken, 'view'));
    return campaign;
  }

  static Future<CommunityBadgeClaim> claimPreview(
    String token, {
    bool recordView = true,
  }) async {
    final raw = await ResourceApi.callRpc('get_community_badge_claim_preview', {
      'p_token': token,
    });
    final claim = CommunityBadgeClaim.fromJson(_resultMap(raw));
    if (recordView) {
      unawaited(recordEvent(claim.campaign.publicToken, 'view'));
    }
    return claim;
  }

  static Future<List<CommunityBadgeCampaign>> owned({
    required int chatId,
    required int ownerTgUserId,
  }) async {
    final raw = await _studioCall('studio-campaigns', ownerTgUserId, {
      'chat_id': chatId,
      'owner_tg_user_id': ownerTgUserId,
    });
    if (raw is! Map) {
      throw const CommunityPassportException('invalid_response');
    }
    final map = Map<String, dynamic>.from(raw);
    if (map['ok'] == false) {
      throw CommunityPassportException('${map['error'] ?? 'unknown'}');
    }
    final campaigns = map['data'];
    if (campaigns is! List) {
      throw const CommunityPassportException('invalid_response');
    }
    return [
      for (final item in campaigns)
        if (item is Map)
          CommunityBadgeCampaign.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  static Future<CommunityBadgeCampaign> create({
    required int chatId,
    required int ownerTgUserId,
    required String chatTitle,
    required String chatUsername,
    required bool isChannel,
    required String badgeTitle,
    required String tagline,
    required CommunityBadgeStyle style,
    required int supply,
    DateTime? expiresAt,
    String? artworkJobId,
    String? artworkAssetId,
    CommunityBadgeTheme? theme,
  }) async {
    final raw = await ResourceApi.callRpc('create_community_badge_v2', {
      'p_chat_id': chatId,
      'p_owner_tg_user_id': ownerTgUserId,
      'p_chat_title': chatTitle,
      'p_chat_username': chatUsername,
      'p_chat_kind': isChannel ? 'channel' : 'group',
      'p_badge_title': badgeTitle,
      'p_tagline': tagline,
      'p_badge_style': style.name,
      'p_supply': supply,
      'p_expires_at': expiresAt?.toUtc().toIso8601String(),
      'p_ai_job_id': artworkJobId,
      'p_ai_asset_id': artworkAssetId,
    });
    return _campaign(raw);
  }

  static Future<CommunityBadgeArtworkJob> uploadArtwork({
    required int chatId,
    required int ownerTgUserId,
    required String idempotencyKey,
    required String artwork,
    bool photoFit = false,
    String? mediaKind,
    Uint8List? media,
  }) async {
    if (!await ResourceController.shared.ensureDevice())
      throw const CommunityPassportException('device_registration_failed');
    final raw = await _studioCall(
      media == null ? 'artwork-v3' : 'artwork-media-v1',
      ownerTgUserId,
      {
        'chat_id': chatId,
        'owner_tg_user_id': ownerTgUserId,
        'idempotency_key': idempotencyKey,
        // A fitted photo has a single, self-contained PNG. Its local
        // thumbnail is not a second asset and has no upload requirement.
        if (!(photoFit && mediaKind == 'hd' && media != null))
          'artwork': artwork,
        if (photoFit) 'photo_fit': 2,
        if (media != null) 'media_kind': mediaKind,
      },
      attachment: media,
    );
    return CommunityBadgeArtworkJob.fromJson(_resultMap(raw));
  }

  static Future<CommunityBadgeStudioDraft?> loadStudioDraft({
    required int chatId,
    required int ownerTgUserId,
  }) async {
    final raw = await _studioCall('studio-load', ownerTgUserId, {
      'binding': 'none',
      'draft_id': chatId,
      'owner_tg_user_id': ownerTgUserId,
    });
    final map = _resultMap(raw);
    if (map['draft'] == null) return null;
    return CommunityBadgeStudioDraft.fromJson(
      Map<String, dynamic>.from(map['draft'] as Map),
    );
  }

  static Future<CommunityBadgeStudioDraft> saveStudioDraft({
    required int chatId,
    required int ownerTgUserId,
    required int expectedRevision,
    required int step,
    required Map<String, dynamic> payload,
  }) async {
    final raw = await _studioCall('studio-save', ownerTgUserId, {
      'binding': 'none',
      'draft_id': chatId,
      'owner_tg_user_id': ownerTgUserId,
      'expected_revision': expectedRevision,
      'step': step,
      'payload': payload,
    });
    return CommunityBadgeStudioDraft.fromJson(_resultMap(raw));
  }

  static Future<CommunityBadgeCampaign?> resolveIssue({
    required int chatId,
    required int owner,
    required String requestId,
    required bool abandon,
  }) async {
    final result = await _studioCall('center-resolve', owner, {
      'owner_tg_user_id': owner,
      'chat_id': chatId,
      'issue_request_id': requestId,
      'abandon': abandon,
    });
    if (result is! Map || result['ok'] != true) {
      throw const CommunityPassportException('invalid_response');
    }
    if (result['data'] is Map) return _campaign(result);
    if (result['abandoned'] != abandon) {
      throw const CommunityPassportException('invalid_response');
    }
    return null;
  }

  static Future<void> discardStudioDraft({
    required int expectedRevision,
    required int chatId,
    required int ownerTgUserId,
  }) async {
    await _studioCall('studio-discard', ownerTgUserId, {
      'expected_revision': expectedRevision,
      'binding': 'none',
      'draft_id': chatId,
      'owner_tg_user_id': ownerTgUserId,
    });
  }

  static Future<CommunityBadgeCampaign> issueStudioDraft({
    required String requestId,
    int draftId = 0,
    String promotionUrl = '',
    required int draftRevision,
    required int ownerTgUserId,
    required String badgeTitle,
    required String tagline,
    required int supply,
    required CommunityBadgeTheme theme,
    DateTime? expiresAt,
    String? artworkJobId,
    String? artworkAssetId,
    CommunityBadgePurpose purpose = CommunityBadgePurpose.custom,
    bool isTargeted = false,
    bool tonTestnet = false,
    bool directNft = false,
    String? seriesSourceId,
    Map<String, dynamic>? motion,
    List<Map<String, dynamic>> styles = const [],
    bool chooseStyle = false,
    bool listed = false,
  }) async {
    final raw = await _studioCall('center-issue', ownerTgUserId, {
      'photo_version': 2,
      if (draftId > 0 && motion != null) 'motion': motion,
      if (tonTestnet) 'ton_testnet': true,
      if (tonTestnet && directNft) 'direct_nft': true,
      if (!tonTestnet && !isTargeted) 'listed': listed,
      'issue_request_id': requestId,
      if (styles.length > 1) ...{
        'styles': styles,
        'style_mode': chooseStyle ? 'choice' : 'random',
      },
      'draft_id': draftId,
      'promotion_url': promotionUrl,
      'draft_revision': draftRevision,
      'binding': 'none',
      'owner_tg_user_id': ownerTgUserId,
      'chat_kind': 'personal',
      'badge_title': badgeTitle,
      'tagline': tagline,
      'supply': supply,
      'expires_at': expiresAt?.toUtc().toIso8601String(),
      'card_theme': theme.toJson(),
      'ai_job_id': artworkJobId,
      'ai_asset_id': artworkAssetId,
      'purpose': purpose.name,
      'distribution': isTargeted ? 'targeted' : 'public',
      'series_source_id': seriesSourceId,
    });
    return _campaign(raw);
  }

  static Future<BadgeCenterPage> centerPage(
    int userId, {
    int? chat,
    String state = 'all',
    String? cursor,
  }) async {
    final raw = await _studioCall('center-page', userId, {
      'sync_drafts': cursor == null,
      'tg_user_id': userId,
      'state': state,
      'chat_id': chat,
      'cursor': cursor,
    });
    if (raw is! Map<String, dynamic> || raw['ok'] != true) {
      throw const CommunityPassportException('invalid_response');
    }
    return BadgeCenterPage.fromJson(raw);
  }

  static Future<CommunityBadgeCampaign> editPhoto(
    int user,
    CommunityBadgeCampaign badge,
    int index,
    String? job,
  ) async => _campaign(
    await _studioCall('edit-motion', user, {
      'tg_user_id': user,
      'campaign_id': badge.id,
      'revision': badge.motionRevision,
      'photo_style': index,
      'photo_job': job,
    }),
  );

  static Future<CommunityBadgeCampaign> editMotion(
    int user,
    CommunityBadgeCampaign badge,
    String? effect,
  ) async => _campaign(
    await _studioCall('edit-motion', user, {
      'tg_user_id': user,
      'campaign_id': badge.id,
      'revision': badge.motionRevision,
      'effect': effect,
    }),
  );
  static Future<CommunityBadgeCampaign> editPromotion(
    int userId,
    CommunityBadgeCampaign campaign,
    String tagline,
    String url,
  ) async => _campaign(
    await _studioCall('edit-promotion', userId, {
      'tg_user_id': userId,
      'campaign_id': campaign.id,
      'promotion_version': campaign.promotionVersion,
      'tagline': tagline,
      'promotion_url': url,
    }),
  );

  static Future<Map<String, dynamic>> portal(
    int user,
    String op, [
    Map<String, Object?> params = const {},
  ]) async => _resultMap(
    await _studioCall('portal', user, {
      ...params,
      'tg_user_id': user,
      'op': op,
    }),
  );

  static Future<Object?> _studioCall(
    String route,
    int ownerTgUserId,
    Map<String, dynamic> body, {
    Uint8List? attachment,
  }) async {
    final accessToken = await OwnerSessionStore.token(ownerTgUserId);
    if (accessToken == null || accessToken.isEmpty) {
      throw const CommunityPassportException('identity_required');
    }
    try {
      if (body['chat_id'] == 0) {
        body = {...body, 'binding': 'none'}..remove('chat_id');
      }
      return await ResourceApi.callFunction(
        'community-badge-ai/$route',
        body,
        attachment: attachment,
        accessToken: accessToken,
      );
    } on StateError catch (error) {
      throw CommunityPassportException(error.message);
    }
  }

  static Future<Map<String, dynamic>> market(
    int user,
    String action, [
    Map<String, dynamic> fields = const {},
  ]) async {
    if (!badgeMarketEnabled) {
      throw const CommunityPassportException('readonly');
    }
    return _resultMap(
      await _studioCall('ton-market', user, {
        ...fields,
        'tg_user_id': user,
        'action': action,
      }),
    );
  }

  static Future<Map<String, dynamic>> walletCall(
    int user,
    String action, {
    String? address,
  }) async {
    if (badgeTestnetOrigin == null) {
      throw const CommunityPassportException('testnet_disabled');
    }
    final response = await _studioCall('ton-wallet', user, {
      'tg_user_id': user,
      'action': action,
      'address': ?address,
    });
    final data = _resultMap(response);
    if (response is Map && response['deferred'] == true) {
      data['deferred'] = true;
    }
    return data;
  }

  static Future<Map<String, dynamic>> transfer(
    int user,
    String action, {
    int? peer,
    String? id,
    String? claimId,
    String? address,
  }) async {
    if (badgeTestnetOrigin == null) {
      throw const CommunityPassportException('testnet_disabled');
    }
    return _resultMap(
      await _studioCall('ton-transfer', user, {
        'tg_user_id': user,
        'action': action,
        'peer': ?peer,
        'id': ?id,
        'claim_id': ?claimId,
        'address': ?address,
      }),
    );
  }

  static Future<BadgeWallet> wallet(
    int user, {
    String action = 'assets',
    String? address,
  }) async =>
      BadgeWallet.fromJson(await walletCall(user, action, address: address));

  static Future<List<String>> giftNotices(int user) async {
    final data = await walletCall(user, 'notices');
    return [
      for (final key in data['data'] as List? ?? const [])
        if (key is String) key.startsWith('transfer:') ? key : 'gift:$key',
    ];
  }

  static Future<CommunityBadgeClaim?> ownedItem(
    int user,
    CommunityBadgeClaim claim,
  ) async {
    if (claim.onChain) {
      return (await wallet(
        user,
      )).items.where((item) => item.held && item.id == claim.id).firstOrNull;
    }
    return (await passport(
      user,
    )).where((item) => item.id == claim.id && item.canWear).firstOrNull;
  }

  static Future<Map<String, dynamic>> earnings(
    int user, {
    String? before,
    String? campaignId,
  }) async {
    if (badgeTestnetOrigin == null) {
      throw const CommunityPassportException('testnet_disabled');
    }
    return _resultMap(
      await _studioCall('ton-earnings', user, {
        'tg_user_id': user,
        'before': ?before,
        'campaign_id': ?campaignId,
      }),
    );
  }

  static Future<Map<String, dynamic>> directOrder(
    CommunityBadgeCampaign campaign,
    int user,
    int? style, {
    String? appearance,
    bool check = false,
  }) async {
    if (!campaign.directNft || badgeTestnetOrigin == null) {
      throw const CommunityPassportException('testnet_disabled');
    }
    return _resultMap(
      await _studioCall('ton-buy', user, {
        if (!check && appearance != null) 'appearance': appearance,
        'tg_user_id': user,
        'token': campaign.publicToken,
        if (campaign.chooseStyle && style != null) 'style_index': style,
        if (check) 'check': true,
      }),
    );
  }

  static Future<Map<String, dynamic>> pricing(
    int user,
    String token,
    String action, {
    int? version,
    List<Map<String, dynamic>>? rules,
  }) async {
    if (badgeTestnetOrigin == null) {
      throw const CommunityPassportException('testnet_disabled');
    }
    return _resultMap(
      await _studioCall('ton-pricing', user, {
        'tg_user_id': user,
        'token': token,
        'action': action,
        if (version != null) 'version': version,
        if (rules != null) 'rules': rules,
      }),
    );
  }

  static Future<Uri> testnetLaunch({
    required String token,
    required int userId,
    required bool issue,
    int? existingChatId,
    int? priceNano,
    List<int> stylePrices = const [],
  }) async {
    final origin = badgeTestnetOrigin;
    if (origin == null || token.isEmpty) {
      throw const CommunityPassportException('testnet_disabled');
    }
    final pricing = <String, dynamic>{
      if (issue && priceNano != null) ...{
        'price_nano': priceNano.toString(),
        if (stylePrices.isNotEmpty)
          'style_prices': [for (final price in stylePrices) '$price'],
        'creator_percent': badgeCreatorPercent,
      },
    };
    final result = _resultMap(
      issue && existingChatId != null
          ? await _studioCall('ton-enable', userId, {
              'token': token,
              'owner_tg_user_id': userId,
              'chat_id': existingChatId,
              ...pricing,
            })
          : await _studioCall('ton-launch', userId, {
              'token': token,
              'tg_user_id': userId,
              'issue': issue,
              ...pricing,
            }),
    );
    final ticket = result['ticket'];
    if (ticket is! String || !RegExp(r'^[0-9a-f-]{72}$').hasMatch(ticket)) {
      throw const CommunityPassportException('invalid_response');
    }
    return origin.replace(
      path: '/pass.html',
      queryParameters: {(issue ? 'token' : 'claim'): token},
      fragment: 'ton=$ticket',
    );
  }

  static Future<CommunityBadgeClaim> claim({
    required String token,
    required int tgUserId,
    bool targeted = false,
    bool tonTestnet = false,
    int? styleIndex,
    String? appearance,
    bool bound = false,
  }) async {
    if (appearance != null || bound || targeted || tonTestnet) {
      final raw = await _studioCall(
        tonTestnet
            ? 'ton-claim'
            : targeted
            ? 'targeted-claim'
            : 'verified-claim',
        tgUserId,
        {
          'token': token,
          'tg_user_id': tgUserId,
          if (appearance != null) 'appearance': appearance,
          if (styleIndex != null) 'style_index': styleIndex,
        },
      );
      return CommunityBadgeClaim.fromJson(_resultMap(raw));
    }
    final raw = await ResourceApi.callRpc(
      styleIndex == null ? 'claim_community_badge' : 'claim_badge_style',
      {
        if (styleIndex != null) 'p_style': styleIndex,
        'p_token': token,
        'p_tg_user_id': tgUserId,
      },
    );
    final map = _resultMap(raw);
    return CommunityBadgeClaim.fromJson(map);
  }

  static Future<List<CommunityBadgeClaim>> passport(int tgUserId) async {
    final raw = await ResourceApi.callRpc('get_community_passport', {
      'p_tg_user_id': tgUserId,
    });
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          CommunityBadgeClaim.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  static Future<void> equipCommunityBadge({
    required int tgUserId,
    required String claimId,
    required CommunityBadgeWearScope scope,
    required int scopeChatId,
  }) async {
    final token = await TelegramIdentitySessionStore.token(tgUserId);
    if (token == null || token.isEmpty) {
      throw const CommunityPassportException('identity_required');
    }
    try {
      await ResourceApi.callFunction('community-badge-ai/wear-equip', {
        'tg_user_id': tgUserId,
        'claim_id': claimId,
        'scope': scope.name,
        'scope_chat_id': scope == CommunityBadgeWearScope.featured
            ? 0
            : scopeChatId,
      }, accessToken: token);
    } on StateError catch (error) {
      throw CommunityPassportException(error.message);
    }
  }

  static Future<void> unequipCommunityBadge({
    required int tgUserId,
    required CommunityBadgeWearScope scope,
    required int scopeChatId,
    String? campaignId,
    String? claimId,
  }) async {
    final token = await TelegramIdentitySessionStore.token(tgUserId);
    if (token == null || token.isEmpty) {
      throw const CommunityPassportException('identity_required');
    }
    try {
      await ResourceApi.callFunction('community-badge-ai/wear-unequip', {
        'tg_user_id': tgUserId,
        'scope': scope.name,
        'scope_chat_id': scopeChatId,
        'campaign_id': ?campaignId,
        'claim_id': ?claimId,
      }, accessToken: token);
    } on StateError catch (error) {
      throw CommunityPassportException(error.message);
    }
  }

  static Future<List<CommunityBadgeWearSlot>> getMyCommunityBadgeWearState({
    required int tgUserId,
  }) async {
    final token = await TelegramIdentitySessionStore.token(tgUserId);
    if (token == null || token.isEmpty) {
      throw const CommunityPassportException('identity_required');
    }
    try {
      final raw = await ResourceApi.callFunction(
        'community-badge-ai/wear-state',
        {'tg_user_id': tgUserId},
        accessToken: token,
      );
      final map = _resultMap(raw);
      final data = map['data'];
      if (data is! List) return const [];
      return [
        for (final item in data)
          if (item is Map)
            CommunityBadgeWearSlot.fromJson(Map<String, dynamic>.from(item)),
      ];
    } on StateError catch (error) {
      throw CommunityPassportException(error.message);
    }
  }

  static Future<List<CommunityBadgeWear>> profileWears(int userId) async {
    final raw = await ResourceApi.callRpc('get_profile_community_badge_wears', {
      'p_user_ids': [userId],
    });
    return raw is List
        ? [
            for (final item in raw)
              if (item is Map)
                CommunityBadgeWear.fromJson(Map<String, dynamic>.from(item)),
          ]
        : const [];
  }

  static Future<List<CommunityBadgeWear>> resolveCommunityBadgeWear({
    required int chatId,
    required Iterable<int> userIds,
  }) async {
    final ids = userIds.where((value) => value > 0).toSet().take(100).toList();
    if (ids.isEmpty) return const [];
    final raw = await ResourceApi.callRpc('resolve_community_badge_wear', {
      'p_chat_id': chatId,
      'p_user_ids': ids,
    });
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          CommunityBadgeWear.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  static CommunityBadgeCampaign _campaign(Object? raw) {
    return CommunityBadgeCampaign.fromJson(_resultMap(raw));
  }

  static Map<String, dynamic> _resultMap(Object? raw) {
    if (raw is! Map) throw const CommunityPassportException('invalid_response');
    final map = Map<String, dynamic>.from(raw);
    if (map['ok'] == false) {
      throw CommunityPassportException('${map['error'] ?? 'unknown'}');
    }
    final data = map['data'];
    return data is Map ? Map<String, dynamic>.from(data) : map;
  }
}
