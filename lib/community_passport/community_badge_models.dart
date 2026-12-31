import 'badge_motion.dart';
import '../l10n/app_localizations.dart';

// Only the test build supplies a wallet origin. Never derive it from a badge
// or an inbound link. In particular, never send a ticket to the public site.
// Priced collections use 10-nanoton units to split each mint exactly.
const badgeCreatorTenths = 7;
const badgeNavoTenths = 10 - badgeCreatorTenths;
const badgeCreatorPercent = badgeCreatorTenths * 10;
const badgeNavoPercent = badgeNavoTenths * 10;

Uri? parseBadgeTestnetOrigin(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    return null;
  }
  if (uri.scheme != 'https' &&
      !(uri.scheme == 'http' &&
          {'127.0.0.1', 'localhost'}.contains(uri.host))) {
    return null;
  }
  return Uri.parse(uri.origin);
}

final badgeTestnetOrigin = parseBadgeTestnetOrigin(
  const String.fromEnvironment('NAVO_TON_TESTNET_ORIGIN'),
);

// Identity and transfer status must survive changes to the build's UI flags.
final badgeMarketEnabled =
    const bool.fromEnvironment('NAVO_TON_MARKET') &&
    badgeTestnetOrigin?.origin == 'https://ton-testnet.navo.im';

enum CommunityBadgePurpose {
  custom,
  founding,
  anniversary,
  event,
  contribution,
}

enum CommunityBadgeStyle { aurora, midnight, sunrise }

CommunityBadgeStyle communityBadgeStyleFromName(String? value) {
  return CommunityBadgeStyle.values.firstWhere(
    (style) => style.name == value,
    orElse: () => CommunityBadgeStyle.aurora,
  );
}

enum CommunityBadgePattern { none, glow, stars, rings, grid, grain }

class CommunityBadgeTheme {
  const CommunityBadgeTheme({
    required this.presetId,
    required this.colors,
    this.angle = 135,
    this.pattern = CommunityBadgePattern.glow,
    this.intensity = .18,
    this.foreground = '#FFFFFF',
    this.version = 1,
  });

  factory CommunityBadgeTheme.fromJson(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) return presets.first;
    final rawColors = json['colors'];
    final colors = rawColors is List
        ? rawColors.map((value) => '$value').where(_validHex).take(3).toList()
        : <String>[];
    final patternName = '${json['pattern'] ?? ''}';
    return CommunityBadgeTheme(
      presetId: '${json['preset_id'] ?? 'custom'}',
      colors: colors.length == 3 ? colors : presets.first.colors,
      angle: ((json['angle'] as num?)?.toDouble() ?? 135).clamp(0, 360),
      pattern: CommunityBadgePattern.values.firstWhere(
        (value) => value.name == patternName,
        orElse: () => CommunityBadgePattern.glow,
      ),
      intensity: ((json['intensity'] as num?)?.toDouble() ?? .18).clamp(0, .35),
      foreground: _validHex('${json['foreground'] ?? ''}')
          ? '${json['foreground']}'.toUpperCase()
          : '#FFFFFF',
      version: (json['version'] as num?)?.toInt() ?? 1,
    );
  }

  factory CommunityBadgeTheme.fromLegacy(CommunityBadgeStyle style) =>
      presets.firstWhere((theme) => theme.presetId == style.name);

  final String presetId;
  final List<String> colors;
  final double angle;
  final CommunityBadgePattern pattern;
  final double intensity;
  final String foreground;
  final int version;

  CommunityBadgeTheme copyWith({
    String? presetId,
    List<String>? colors,
    double? angle,
    CommunityBadgePattern? pattern,
    double? intensity,
    String? foreground,
  }) => CommunityBadgeTheme(
    presetId: presetId ?? this.presetId,
    colors: colors ?? this.colors,
    angle: angle ?? this.angle,
    pattern: pattern ?? this.pattern,
    intensity: intensity ?? this.intensity,
    foreground: foreground ?? this.foreground,
    version: version,
  );

  Map<String, dynamic> toJson() => {
    'version': version,
    'preset_id': presetId,
    'colors': colors,
    'angle': angle.round(),
    'pattern': pattern.name,
    'intensity': double.parse(intensity.toStringAsFixed(2)),
    'foreground': foreground,
  };

  static bool _validHex(String value) =>
      RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(value);

  static const presets = <CommunityBadgeTheme>[
    CommunityBadgeTheme(
      presetId: 'aurora',
      colors: ['#111936', '#2547A8', '#40D7B2'],
    ),
    CommunityBadgeTheme(
      presetId: 'midnight',
      colors: ['#090B13', '#242A40', '#806BFF'],
      pattern: CommunityBadgePattern.stars,
    ),
    CommunityBadgeTheme(
      presetId: 'sunrise',
      colors: ['#3B173E', '#E45B62', '#FFC76B'],
    ),
    CommunityBadgeTheme(
      presetId: 'ocean',
      colors: ['#061C32', '#087E8B', '#7FDBDA'],
      pattern: CommunityBadgePattern.rings,
    ),
    CommunityBadgeTheme(
      presetId: 'forest',
      colors: ['#102820', '#28705B', '#D0A94B'],
      pattern: CommunityBadgePattern.grain,
    ),
    CommunityBadgeTheme(
      presetId: 'candy',
      colors: ['#5B3FD1', '#E85AAD', '#FFCA6A'],
    ),
    CommunityBadgeTheme(
      presetId: 'mono',
      colors: ['#080808', '#383838', '#BEBEBE'],
      pattern: CommunityBadgePattern.grid,
    ),
    CommunityBadgeTheme(
      presetId: 'royal',
      colors: ['#160B33', '#542A8B', '#D6B75A'],
      pattern: CommunityBadgePattern.rings,
    ),
  ];
}

class BadgeStyleOption {
  const BadgeStyleOption(this.url, this.quantity, this.remaining);
  final String url;
  final int quantity;
  final int remaining;
}

class CommunityBadgeCampaign {
  CommunityBadgeCampaign({
    required this.id,
    required this.publicToken,
    required this.chatId,
    required this.chatTitle,
    required this.chatUsername,
    required this.isChannel,
    required this.badgeTitle,
    required this.tagline,
    this.promotionUrl = '',
    this.promotionVersion = 0,
    required this.style,
    CommunityBadgeTheme? theme,
    this.styles = const [],
    this.looks = const [],
    this.motionMode = 'one',
    this.motionRevision = 0,
    this.motionDisplay,
    this.updatedPhotos = const {},
    this.appearance,
    this.chooseStyle = false,
    this.styleIndex,
    this.artworkUrl = '',
    this.artworkThumbUrl = '',
    this.visualSpec = const {},
    this.artworkVersion = 0,
    this.hasJoinLink = false,
    this.purpose = CommunityBadgePurpose.custom,
    this.isTargeted = false,
    this.tonTestnet = false,
    this.directNft = false,
    this.stylePrices = const [],
    this.tonExisting = false,
    this.tonCollection = '',
    this.tonPriceNano,
    this.tonLegacy = false,
    this.claimedByMe = false,
    this.seriesId = '',
    this.edition = 1,
    required this.supply,
    required this.claimedCount,
    required this.status,
    required this.createdAt,
    this.expiresAt,
  }) : theme = theme ?? CommunityBadgeTheme.fromLegacy(style);

  factory CommunityBadgeCampaign.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('binding')) {
      final personal = json['binding'] == 'none';
      final chat = json['chat_id'];
      if (personal
          ? (chat != null ||
                json['chat_kind'] != 'personal' ||
                json['has_join_link'] == true ||
                (json['chat_username'] ?? '') != '')
          : (json['binding'] != 'community' ||
                chat is! int ||
                chat >= 0 ||
                json['chat_kind'] == 'personal')) {
        throw const FormatException('Invalid badge binding');
      }
    }
    final options = badgeOptions(json['motion']);
    final display = json['motion_display'] as String?;
    final key =
        display ??
        json['appearance'] as String? ??
        options.firstOrNull?.firstOrNull;
    return CommunityBadgeCampaign(
      looks: options,
      motionMode: json['motion']?['mode'] ?? 'one',
      motionRevision: json['motion_revision'] ?? 0,
      motionDisplay: display,
      updatedPhotos: json['photo_display'] is Map
          ? (json['photo_display'] as Map).keys
                .map((v) => int.tryParse('$v'))
                .whereType<int>()
                .toSet()
          : const {},
      appearance: json['appearance'] as String?,
      id: '${json['id'] ?? ''}',
      publicToken: '${json['public_token'] ?? ''}',
      chatId: (json['chat_id'] as num?)?.toInt() ?? 0,
      chatTitle: json['chat_kind'] == 'personal'
          ? AppStrings.t('badgePersonal')
          : '${json['chat_title'] ?? ''}',
      chatUsername: '${json['chat_username'] ?? ''}',
      isChannel: json['chat_kind'] == 'channel',
      badgeTitle: '${json['badge_title'] ?? ''}',
      tagline: '${json['tagline'] ?? ''}',
      promotionUrl:
          normalizeBadgePromotion(json['promotion_url'] as String? ?? '') ?? '',
      promotionVersion: (json['promotion_version'] as num?)?.toInt() ?? 0,
      style: communityBadgeStyleFromName(json['badge_style'] as String?),
      theme: json['card_theme'] is Map
          ? CommunityBadgeTheme.fromJson(
              Map<String, dynamic>.from(json['card_theme'] as Map),
            )
          : null,
      styles: [
        if (json['styles'] is List)
          for (final (i, option) in (json['styles'] as List).indexed)
            BadgeStyleOption(
              badgeLook(
                option['url'] as String,
                display ?? options.elementAtOrNull(i)?.firstOrNull,
              ),
              option['qty'] as int,
              option['left'] as int,
            ),
      ],
      chooseStyle: json['style_mode'] == 'choice',
      styleIndex: json['style_index'] as int?,
      artworkUrl: badgeLook('${json['artwork_url'] ?? ''}', key),
      artworkThumbUrl: badgeLook('${json['artwork_thumb_url'] ?? ''}', key),
      visualSpec: json['visual_spec'] is Map
          ? Map<String, dynamic>.from(json['visual_spec'] as Map)
          : const {},
      artworkVersion: (json['artwork_version'] as num?)?.toInt() ?? 0,
      hasJoinLink: json['has_join_link'] == true,
      purpose: CommunityBadgePurpose.values.firstWhere(
        (v) => v.name == json['purpose'],
        orElse: () => CommunityBadgePurpose.custom,
      ),
      isTargeted: json['distribution'] == 'targeted',
      tonTestnet: json['ton_testnet'] == true,
      directNft: json['direct_nft'] == true,
      stylePrices: [
        for (final v in json['ton_style_prices'] as List? ?? const [])
          int.parse('$v'),
      ],
      tonExisting: json['ton_existing'] == true,
      tonPriceNano: int.tryParse('${json['ton_price_nano']}'),
      tonLegacy: json['ton_legacy'] == true,
      tonCollection: '${json['ton_collection'] ?? ''}',
      claimedByMe: json['claimed_by_me'] == true,
      seriesId: '${json['series_id'] ?? json['id'] ?? ''}',
      edition: (json['edition'] as num?)?.toInt() ?? 1,
      supply: (json['supply'] as num?)?.toInt() ?? 0,
      claimedCount: (json['claimed_count'] as num?)?.toInt() ?? 0,
      status: '${json['status'] ?? 'active'}',
      createdAt:
          DateTime.tryParse('${json['created_at'] ?? ''}') ?? DateTime.now(),
      expiresAt: DateTime.tryParse('${json['expires_at'] ?? ''}'),
    );
  }

  final String id;
  final String publicToken;
  final int chatId;
  final String chatTitle;
  final String chatUsername;
  final bool isChannel;
  final String badgeTitle;
  final String tagline, promotionUrl;
  final int promotionVersion;
  final CommunityBadgeStyle style;
  final CommunityBadgeTheme theme;
  final List<List<String>> looks;
  final String motionMode;
  final String? motionDisplay, appearance;
  final int motionRevision;
  final Set<int> updatedPhotos;
  final List<BadgeStyleOption> styles;
  final bool chooseStyle;
  final int? styleIndex;

  // A shared proof suggests a design only for a choice edition. Never
  // substitute a different design or price when the shared one is gone.
  int? availableDesign(int? index) {
    if (!chooseStyle || index == null || index < 0 || index >= styles.length) {
      return null;
    }
    return styles[index].remaining > 0 ? index : null;
  }

  final String artworkUrl;
  final String artworkThumbUrl;
  final Map<String, dynamic> visualSpec;
  final int artworkVersion;
  final bool hasJoinLink;
  final CommunityBadgePurpose purpose;
  final bool isTargeted;
  final bool tonTestnet;
  final bool directNft;
  final List<int> stylePrices;
  int? priceAt(int? index) =>
      index != null && index >= 0 && index < stylePrices.length
      ? stylePrices[index]
      : tonPriceNano;
  final bool tonExisting;
  bool get pendingNftActivation => tonExisting && !tonTestnet;
  final String tonCollection;
  final int? tonPriceNano;
  final bool tonLegacy;
  bool get isBound => chatId != 0;
  bool get awaitingTestnetIssue => tonTestnet && tonCollection.isEmpty;
  String get _webOrigin => tonTestnet && badgeTestnetOrigin != null
      ? badgeTestnetOrigin!.origin
      : 'https://www.navo.im';
  final bool claimedByMe;
  final String seriesId;
  final int edition;
  final int supply;
  final int claimedCount;
  final String status;
  final DateTime createdAt;
  final DateTime? expiresAt;

  bool get isAvailable =>
      status == 'active' &&
      claimedCount < supply &&
      (expiresAt == null || expiresAt!.isAfter(DateTime.now()));

  String get claimUrl =>
      '${tonExisting ? 'https://www.navo.im' : _webOrigin}/pass.html?token=${Uri.encodeQueryComponent(publicToken)}';

  String get appLink =>
      'navo://passport?token=${Uri.encodeQueryComponent(publicToken)}';
}

class CommunityBadgeStudioDraft {
  const CommunityBadgeStudioDraft({
    required this.revision,
    required this.step,
    required this.payload,
    required this.updatedAt,
    required this.expiresAt,
  });

  factory CommunityBadgeStudioDraft.fromJson(Map<String, dynamic> json) =>
      CommunityBadgeStudioDraft(
        revision: (json['revision'] as num?)?.toInt() ?? 0,
        step: (json['step'] as num?)?.toInt() ?? 0,
        payload: json['payload'] is Map
            ? Map<String, dynamic>.from(json['payload'] as Map)
            : const {},
        updatedAt:
            DateTime.tryParse('${json['updated_at'] ?? ''}') ?? DateTime.now(),
        expiresAt:
            DateTime.tryParse('${json['expires_at'] ?? ''}') ??
            DateTime.now().add(const Duration(days: 7)),
      );

  final int revision;
  final int step;
  final Map<String, dynamic> payload;
  final DateTime updatedAt;
  final DateTime expiresAt;
}

class CommunityBadgeArtworkDraft {
  const CommunityBadgeArtworkDraft({
    required this.id,
    required this.url,
    this.mediaUrl,
  });

  factory CommunityBadgeArtworkDraft.fromJson(Map<String, dynamic> json) =>
      CommunityBadgeArtworkDraft(
        id: '${json['id'] ?? ''}',
        url: '${json['url'] ?? ''}',
        mediaUrl: json['media_url'] as String?,
      );

  final String id;
  final String url;
  final String? mediaUrl;
}

class CommunityBadgeArtworkJob {
  const CommunityBadgeArtworkJob({
    required this.id,
    required this.status,
    required this.drafts,
  });

  factory CommunityBadgeArtworkJob.fromJson(Map<String, dynamic> json) =>
      CommunityBadgeArtworkJob(
        id: '${json['job_id'] ?? ''}',
        status: '${json['status'] ?? ''}',
        drafts: [
          if (json['drafts'] is List)
            for (final item in json['drafts'] as List)
              if (item is Map)
                CommunityBadgeArtworkDraft.fromJson(
                  Map<String, dynamic>.from(item),
                ),
        ],
      );

  final String id;
  final String status;
  final List<CommunityBadgeArtworkDraft> drafts;
}

enum BadgeNftState { available, minted, gifted }

class CommunityBadgeClaim {
  const CommunityBadgeClaim({
    required this.id,
    required this.publicToken,
    required this.campaign,
    required this.serialNumber,
    required this.claimedAt,
    this.nftState,
    this.nftNotice = false,
    this.held = false,
    this.received = false,
    this.wallet = '',
    this.ownershipId = '',
    this.heldSince,
  });

  factory CommunityBadgeClaim.fromJson(
    Map<String, dynamic> json, {
    String wallet = '',
  }) {
    final campaignRaw = json['campaign'];
    final state = BadgeNftState.values
        .where((v) => v.name == json['nft_state'])
        .firstOrNull;
    return CommunityBadgeClaim(
      nftState: state,
      wallet: wallet,
      held: wallet.isNotEmpty && json['held'] == true,
      received: json['received'] == true,
      ownershipId: '${json['ownership_id'] ?? ''}',
      heldSince: DateTime.tryParse('${json['held_since'] ?? ''}'),
      nftNotice: json['nft_notice'] == true && state == BadgeNftState.available,
      id: '${json['id'] ?? ''}',
      publicToken: '${json['public_token'] ?? ''}',
      campaign: CommunityBadgeCampaign.fromJson(
        campaignRaw is Map
            ? Map<String, dynamic>.from(campaignRaw)
            : Map<String, dynamic>.from(json),
      ),
      serialNumber: (json['serial_no'] as num?)?.toInt() ?? 0,
      claimedAt:
          DateTime.tryParse('${json['claimed_at'] ?? ''}') ?? DateTime.now(),
    );
  }

  final String id;
  final String publicToken;
  final CommunityBadgeCampaign campaign;
  final int serialNumber;
  final DateTime claimedAt;
  final BadgeNftState? nftState;
  final bool nftNotice;
  final bool held, received;
  final String wallet, ownershipId;
  final DateTime? heldSince;
  bool get onChain =>
      nftState == BadgeNftState.minted || nftState == BadgeNftState.gifted;
  bool get canWear => !onChain || held;
  String get noticeKey =>
      received && held && ownershipId.isNotEmpty ? 'gift:$ownershipId' : id;
  // Personal states for the same public numbered card must not bleed between accounts.
  String get statusKey => wallet.isEmpty ? publicToken : '$publicToken@$wallet';

  bool get supportsNft =>
      badgeTestnetOrigin != null &&
      campaign.tonTestnet &&
      campaign.tonCollection.isNotEmpty &&
      publicToken.isNotEmpty;

  String get proofUrl => publicToken.isEmpty
      ? campaign.claimUrl
      : '${campaign._webOrigin}/pass.html?claim=${Uri.encodeQueryComponent(publicToken)}';
}

class BadgeWallet {
  const BadgeWallet({
    this.address = '',
    this.pending = '',
    this.items = const [],
    this.deferred = false,
    this.slots,
  });
  factory BadgeWallet.fromJson(Map<String, dynamic> json) {
    final address = json['address'] as String? ?? '';
    return BadgeWallet(
      address: address,
      pending: json['pending'] as String? ?? '',
      deferred: json['deferred'] == true,
      slots: json['slots'] is List
          ? [
              for (final slot in json['slots'] as List)
                if (slot is Map)
                  CommunityBadgeWearSlot.fromJson(
                    Map<String, dynamic>.from(slot),
                  ),
            ]
          : null,
      items: [
        for (final entry in json['items'] as List? ?? const [])
          if (entry is Map)
            CommunityBadgeClaim.fromJson(
              Map<String, dynamic>.from(entry),
              wallet: address,
            ),
      ],
    );
  }
  final String address, pending;
  final bool deferred;
  final List<CommunityBadgeWearSlot>? slots;
  final List<CommunityBadgeClaim> items;
  int get count => items.where((item) => item.held).length;
  List<CommunityBadgeClaim> merge(List<CommunityBadgeClaim> claims) {
    final byId = {for (final item in items) item.id: item};
    final originals = claims.map((c) => byId.remove(c.id) ?? c).toList();
    return [
      ...byId.values.where((c) => c.held),
      ...originals,
      ...byId.values.where((c) => !c.held),
    ];
  }
}

enum CommunityBadgeWearScope { chat, featured }

class CommunityBadgeWearSlot {
  const CommunityBadgeWearSlot({
    this.claimId = '',
    required this.scope,
    required this.scopeChatId,
    required this.campaignId,
    required this.updatedAt,
  });

  factory CommunityBadgeWearSlot.fromJson(Map<String, dynamic> json) =>
      CommunityBadgeWearSlot(
        claimId: json['claim_id'] as String? ?? '',
        scope: CommunityBadgeWearScope.values.firstWhere(
          (value) => value.name == '${json['scope'] ?? ''}',
          orElse: () => CommunityBadgeWearScope.featured,
        ),
        scopeChatId: (json['scope_chat_id'] as num?)?.toInt() ?? 0,
        campaignId: '${json['campaign_id'] ?? ''}',
        updatedAt:
            DateTime.tryParse('${json['updated_at'] ?? ''}') ?? DateTime.now(),
      );

  final String claimId;
  bool matches(CommunityBadgeClaim claim) => claimId.isNotEmpty
      ? claimId == claim.id
      : campaignId == claim.campaign.id;
  final CommunityBadgeWearScope scope;
  final int scopeChatId;
  final String campaignId;
  final DateTime updatedAt;
}

class CommunityBadgeWear {
  const CommunityBadgeWear({
    required this.userId,
    required this.claimId,
    required this.serialNumber,
    required this.campaignId,
    required this.chatId,
    required this.chatTitle,
    required this.chatUsername,
    required this.badgeTitle,
    required this.artworkUrl,
    required this.claimUrl,
    required this.isContextual,
  });

  factory CommunityBadgeWear.fromJson(Map<String, dynamic> json) =>
      CommunityBadgeWear(
        userId: (json['tg_user_id'] as num?)?.toInt() ?? 0,
        claimId: '${json['claim_id'] ?? ''}',
        serialNumber: (json['serial_no'] as num?)?.toInt() ?? 0,
        campaignId: '${json['campaign_id'] ?? ''}',
        chatId: (json['chat_id'] as num?)?.toInt() ?? 0,
        chatTitle: '${json['chat_title'] ?? ''}',
        chatUsername: '${json['chat_username'] ?? ''}',
        badgeTitle: '${json['badge_title'] ?? ''}',
        artworkUrl: '${json['artwork_url'] ?? ''}',
        claimUrl: '${json['claim_url'] ?? ''}',
        isContextual: json['is_contextual'] == true,
      );

  final int userId;
  final String claimId;
  final int serialNumber;
  final String campaignId;
  final int chatId;
  final String chatTitle;
  final String chatUsername;
  final String badgeTitle;
  final String artworkUrl;
  final String claimUrl;
  final bool isContextual;
}

class CommunityBadgePage {
  const CommunityBadgePage({
    required this.items,
    this.nextCursor,
    this.identityVerified = false,
  });
  final List<CommunityBadgeCampaign> items;
  final String? nextCursor;
  final bool identityVerified;
}

String communityBadgeStatusKey(
  CommunityBadgeCampaign campaign, {
  DateTime? now,
}) {
  if (campaign.claimedByMe) return 'badgeGrantClaimed';
  if (campaign.expiresAt != null &&
      !campaign.expiresAt!.isAfter(now ?? DateTime.now())) {
    return 'badgeCatalogExpired';
  }
  if (campaign.status == 'paused') return 'badgeCatalogPaused';
  if (campaign.status != 'active') return 'badgeCatalogClosed';
  if (campaign.claimedCount >= campaign.supply) return 'badgeCatalogSoldOut';
  return 'badgeCatalogAvailable';
}

class BadgeCenterPage {
  // importFailed is present only on a successful, complete studio index.
  final bool hasDraftIndex;
  BadgeCenterPage.fromJson(Map<String, dynamic> json)
    : hasDraftIndex = json['importFailed'] == false && json['drafts'] is List,
      campaigns = (json['data'] as List)
          .cast<Map<String, dynamic>>()
          .map(CommunityBadgeCampaign.fromJson)
          .toList(),
      cursor = json['next_cursor'] as String?,
      serverTime = DateTime.tryParse(json['server_time'] as String? ?? ''),
      chats = {
        for (final c in json['chats'] as List? ?? [])
          (c['chat_id'] as num).toInt(): c['chat_title'] as String,
      },
      draftInfo = {
        for (final d in json['drafts'] as List? ?? [])
          ((d['draft_id'] ?? d['chat_id'] ?? 0) as num).toInt(): (
            title: (d['title'] as String? ?? '').trim(),
            count: (d['count'] as num?)?.toInt() ?? 0,
            thumb: d['thumb'] as String? ?? '',
            expiry: DateTime.tryParse(d['expires_at'] as String? ?? ''),
          ),
      },
      drafts = {
        for (final d in json['drafts'] as List? ?? [])
          ((d['draft_id'] ?? d['chat_id'] ?? 0) as num).toInt(): DateTime.parse(
            d['updated_at'] as String,
          ).toLocal(),
      };
  final List<CommunityBadgeCampaign> campaigns;
  final String? cursor;
  final DateTime? serverTime;
  final Map<int, String> chats;
  final Map<int, DateTime> drafts;
  final Map<int, ({String title, int count, String thumb, DateTime? expiry})>
  draftInfo;
}

/// Empty clears a promotion. Invalid links must never silently become empty.
String? normalizeBadgePromotion(String input) {
  var value = input.trim();
  if (value.isEmpty) return '';
  if (value.length > 2048 ||
      RegExp(r'[\s\\\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(value))
    return null;
  if (RegExp(r'^@[a-zA-Z][a-zA-Z0-9_]{3,31}$').hasMatch(value)) {
    return 'https://t.me/${value.substring(1)}';
  }
  if (RegExp(r'^(?:t\.me|telegram\.me)/', caseSensitive: false).hasMatch(value))
    value = 'https://$value';
  if (!RegExp(
    r'^https://[a-z0-9.-]+(?::[0-9]+)?(?:[/?#]|$)',
    caseSensitive: false,
  ).hasMatch(value))
    return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.userInfo.isNotEmpty ||
      uri.host.isEmpty ||
      !uri.host.contains('.') ||
      uri.host
          .split('.')
          .any(
            (part) =>
                part.isEmpty || part.startsWith('-') || part.endsWith('-'),
          ) ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.toString().length > 2048)
    return null;
  return uri.toString();
}
