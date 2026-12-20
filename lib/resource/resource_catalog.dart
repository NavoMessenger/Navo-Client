//
//  resource_catalog.dart
//
//  Resource plaza models: curated Telegram resource directory entries and
//  secondary categories. The catalog itself is always fetched online from the
//  backend (see ResourceApi.fetchCatalog); no local seed/cache is used as a
//  placeholder when the plaza opens.
//

import '../chat/chat_invite.dart';

enum ResourceKind { channel, group, bot }

/// 服务端二级分类（多语言标签），客户端展示与提交时使用。
class ResourceCategory {
  const ResourceCategory({
    required this.slug,
    this.labels = const {},
    this.sort = 0,
  });

  final String slug;
  final Map<String, String> labels;
  final int sort;

  factory ResourceCategory.fromJson(
    Map<String, dynamic> json,
  ) => ResourceCategory(
    slug: (json['id'] as String?)?.trim() ?? '',
    labels: {
      for (final e
          in (json['labels'] is Map ? json['labels'] as Map : const {}).entries)
        if (e.key is String && e.value is String)
          e.key as String: e.value as String,
    },
    sort: json['sort'] is num ? (json['sort'] as num).toInt() : 0,
  );
}

class ResourceEntry {
  const ResourceEntry({
    required this.id,
    required this.title,
    required this.username,
    required this.kind,
    required this.category,
    required this.description,
    this.dbId,
    this.language = 'all',
    this.tags = const [],
    this.recommended = false,
    this.memberCount,
    this.inviteLink,
    this.claimStatus = 'unclaimed',
    this.claimSource = '',
    this.promoScore = 0,
    this.createdAt,
    this.verifiedMemberCount,
    this.verifiedOnlineCount,
    this.lastActiveAt,
    this.chatId,
    this.avatarUrl,
    this.promotionStartedAt,
    this.promotionUntil,
  });

  final String id;

  /// Backend numeric id (from the remote catalog) used for attribution RPCs.
  final int? dbId;
  final String title;
  final String username;
  final ResourceKind kind;
  final String category;
  final String description;
  final String language;
  final List<String> tags;

  /// 单一推荐徽章：推荐条目在广场排最前，之后按得分排序。
  final bool recommended;
  final int? memberCount;

  /// 私密群/频道的邀请链接（无公开 username 时使用）。
  final String? inviteLink;

  /// 'unclaimed' → 采集/录入条目，可被群主认领；'claimed' → 已有所有者。
  final String claimStatus;

  /// 条目来源（'awesome-telegram' / '' = 用户提交或手工录入）。
  final String claimSource;

  /// 服务端 30 天滚动推广分（opens*1 + views*1 + joins*3 + installs*6），
  /// 推荐条目排最前，其余完全按此得分排序。
  final int promoScore;

  /// 上架时间（“最新”排序用）。
  final DateTime? createdAt;

  /// 官方校验后的真实成员数（客户端 TDLib 上报）。
  final int? verifiedMemberCount;

  /// 官方校验后的在线人数（群组）。
  final int? verifiedOnlineCount;

  /// 官方校验后的最近消息时间。
  final DateTime? lastActiveAt;

  /// 服务端预解析的 chat_id（Bot API 按用户名解析）：加入/头像/校验
  /// 优先按 id 走 getChat/joinChat，避免触发 searchPublicChat 限流（429）。
  final int? chatId;

  /// 服务端从 t.me/s 页面解析的头像 CDN URL（不依赖 TDLib，零限流）。
  final String? avatarUrl;

  /// 付费推广时段（运营后台设置）：开始时间，可空。
  final DateTime? promotionStartedAt;

  /// 付费推广时段：结束时间，可空。
  final DateTime? promotionUntil;

  /// 当前是否处于有效推广期（已开始且未结束；开始时间可空视为立即生效）。
  bool get promoted {
    final until = promotionUntil;
    if (until == null) return false;
    final now = DateTime.now();
    if (!until.isAfter(now)) return false;
    final started = promotionStartedAt;
    return started == null || !started.isAfter(now);
  }

  ChatInvite? get shareLink {
    final name = username.trim();
    if (name.isNotEmpty && !name.startsWith('entry-'))
      return ChatInvite.public(name);
    final url = inviteLink;
    return url == null || url.isEmpty ? null : ChatInvite.original(url);
  }

  factory ResourceEntry.fromJson(Map<String, dynamic> json) {
    final kind = switch ((json['kind'] as String?)?.trim().toLowerCase()) {
      'group' => ResourceKind.group,
      'bot' => ResourceKind.bot,
      _ => ResourceKind.channel,
    };
    return ResourceEntry(
      id: (json['id'] as String?)?.trim() ?? '',
      dbId: json['db_id'] is num ? (json['db_id'] as num).toInt() : null,
      title: (json['title'] as String?)?.trim() ?? '',
      username: ((json['username'] as String?)?.trim() ?? '').replaceFirst(
        '@',
        '',
      ),
      kind: kind,
      category: (json['category'] as String?)?.trim() ?? 'community',
      description: (json['description'] as String?)?.trim() ?? '',
      language: (json['language'] as String?)?.trim() ?? 'all',
      tags: [
        for (final t in json['tags'] is List ? json['tags'] as List : const [])
          '$t'.trim(),
      ].where((t) => t.isNotEmpty).toList(),
      recommended: json['recommended'] == true,
      memberCount: json['members'] is num
          ? (json['members'] as num).toInt()
          : null,
      inviteLink: (json['invite_link'] as String?)?.trim(),
      claimStatus: (json['claim_status'] as String?)?.trim() == 'claimed'
          ? 'claimed'
          : 'unclaimed',
      claimSource: (json['claim_source'] as String?)?.trim() ?? '',
      promoScore: json['promo_score'] is num
          ? (json['promo_score'] as num).toInt()
          : 0,
      createdAt: json['created_at'] is String
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      promotionStartedAt: json['promotion_started_at'] is String
          ? DateTime.tryParse(json['promotion_started_at'] as String)
          : null,
      promotionUntil: json['promotion_until'] is String
          ? DateTime.tryParse(json['promotion_until'] as String)
          : null,
      verifiedMemberCount: json['verified_member_count'] is num
          ? (json['verified_member_count'] as num).toInt()
          : null,
      verifiedOnlineCount: json['verified_online_count'] is num
          ? (json['verified_online_count'] as num).toInt()
          : null,
      lastActiveAt: json['last_active_at'] is String
          ? DateTime.tryParse(json['last_active_at'] as String)
          : null,
      chatId: json['chat_id'] is num ? (json['chat_id'] as num).toInt() : null,
      avatarUrl: (json['avatar_url'] as String?)?.trim(),
    );
  }
}

/// 语言归一化：tgram 用的是全名（english/russian），种子用代码（en/ru）。
/// 返回两字母代码或 'all'（未知归为其他）。
String resourceLanguageCode(String? raw) {
  final v = (raw ?? '').trim().toLowerCase();
  if (v.isEmpty || v == 'all' || v == 'any') return 'all';
  const map = <String, String>{
    'zh': 'zh',
    'zh-hans': 'zh',
    'zh-hant': 'zh',
    'zh_cn': 'zh',
    'chinese': 'zh',
    '中文': 'zh',
    'en': 'en',
    'en-us': 'en',
    'en-gb': 'en',
    'english': 'en',
    'english language': 'en',
    'ru': 'ru',
    'russian': 'ru',
    'de': 'de',
    'german': 'de',
    'es': 'es',
    'spanish': 'es',
    'fr': 'fr',
    'french': 'fr',
    'pt': 'pt',
    'portuguese': 'pt',
    'it': 'it',
    'italian': 'it',
    'tr': 'tr',
    'turkish': 'tr',
    'pl': 'pl',
    'polish': 'pl',
    'nl': 'nl',
    'dutch': 'nl',
    'uk': 'uk',
    'ukrainian': 'uk',
    'ar': 'ar',
    'arabic': 'ar',
    'id': 'id',
    'indonesian': 'id',
    'ms': 'ms',
    'malay': 'ms',
    'ja': 'ja',
    'japanese': 'ja',
    'ko': 'ko',
    'korean': 'ko',
  };
  return map[v] ?? 'other';
}

abstract final class ResourceCategories {
  static const tech = 'tech';
  static const tools = 'tools';
  static const news = 'news';
  static const learning = 'learning';
  static const life = 'life';
  static const community = 'community'; // 历史分类：不再出现在二级选择器
  static const bots = 'bots'; // 历史分类：不再出现在二级选择器
  static const entertainment = 'entertainment';
  static const gaming = 'gaming';
  static const anime = 'anime';
  static const music = 'music';
  static const movies = 'movies';
  static const crypto = 'crypto';
  static const programming = 'programming';
  static const design = 'design';
  static const food = 'food';
  static const travel = 'travel';
  static const sports = 'sports';

  // 一级分类（群组/频道/机器人）由聊天类型自动识别；二级分类只列内容主题。
  static const all = [
    tech,
    tools,
    news,
    learning,
    life,
    entertainment,
    gaming,
    anime,
    music,
    movies,
    crypto,
    programming,
    design,
    food,
    travel,
    sports,
  ];

  static const defaultCategory = tech;

  static bool contains(String id) => all.contains(id);
}
