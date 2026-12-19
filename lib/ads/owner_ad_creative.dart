//
//  owner_ad_creative.dart
//
//  Owner-defined ad creative for a chat (channel / group / bot).
//  Rendered by the Navo client in place of AdMob slots when enabled.
//

import '../tdlib/json_helpers.dart';

/// 底部按钮数量上限。
const int ownerAdMaxBottomButtons = 5;

/// 底部按钮标签输入长度上限（与服务端 cta_label 截断一致）。
const int ownerAdMaxBottomLabelLength = 40;

/// 链接归一化：`@xxx` → `https://t.me/xxx`；其余仅接受 http/https；
/// 非法返回空字符串。
String normalizeOwnerAdLink(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return '';
  if (v.startsWith('@')) {
    final name = v.substring(1).trim();
    if (name.isEmpty || !RegExp(r'^[A-Za-z0-9_]{3,32}$').hasMatch(name)) {
      return '';
    }
    return 'https://t.me/$name';
  }
  final address =
      RegExp(
        r'^(?:t\.me|telegram\.me|telegram\.dog|navo\.social)/',
        caseSensitive: false,
      ).hasMatch(v)
      ? 'https://$v'
      : v;
  final uri = Uri.tryParse(address);
  if (uri == null) return '';
  if (uri.scheme != 'http' && uri.scheme != 'https') return '';
  return address;
}

class OwnerAdCreative {
  const OwnerAdCreative({
    this.id = 0,
    this.chatId = 0,
    this.ownerTg = 0,
    this.title = '',
    this.text = '',
    this.mediaUrl = '',
    this.ctaLabel = '',
    this.ctaUrl = '',
    this.position = 0,
    this.enabled = true,
    this.status = 'active',
    this.reportCount = 0,
    this.slotType = 'feed',
    this.actionType = 'link',
  });

  final int id;
  final int chatId;
  final int ownerTg;
  final String title;
  final String text;
  final String mediaUrl;
  final String ctaLabel;
  final String ctaUrl;
  final int position;
  final bool enabled;

  /// 'active' | 'hidden'（owner 列表返回；公开列表只含 active）。
  final String status;
  final int reportCount;

  /// 位点：'banner' | 'feed' | 'interstitial' | 'bottom'。
  final String slotType;

  /// 动作：'link'（跳转 cta_url）| 'send_text'（发送 text）。
  final String actionType;

  bool get hasMedia => mediaUrl.trim().isNotEmpty;
  bool get isActive => status == 'active';

  factory OwnerAdCreative.fromJson(Map<String, dynamic> json) {
    return OwnerAdCreative(
      id: json.int64('id') ?? 0,
      chatId: json.int64('chat_id') ?? 0,
      ownerTg: json.int64('owner_tg') ?? 0,
      title: json.str('title') ?? '',
      text: json.str('text') ?? '',
      mediaUrl: json.str('media_url') ?? '',
      ctaLabel: json.str('cta_label') ?? '',
      ctaUrl: json.str('cta_url') ?? '',
      position: json.integer('position') ?? 0,
      enabled: json.boolean('enabled') ?? true,
      status: json.str('status') ?? 'active',
      reportCount: json.integer('report_count') ?? 0,
      slotType: json.str('slot_type') ?? 'feed',
      actionType: json.str('action_type') ?? 'link',
    );
  }

  /// Upsert 请求体（服务端 upsert_chat_ad_creative 契约）。
  Map<String, Object?> toUpsertJson() => {
    'p_id': id == 0 ? null : id,
    'p_chat_id': chatId,
    'p_owner_tg': ownerTg,
    'p_title': title,
    'p_text': text,
    'p_media_url': mediaUrl,
    'p_cta_label': ctaLabel,
    'p_cta_url': ctaUrl,
    'p_enabled': enabled,
    'p_slot_type': slotType,
    'p_action_type': actionType,
  };

  OwnerAdCreative copyWith({
    int? id,
    int? chatId,
    int? ownerTg,
    String? title,
    String? text,
    String? mediaUrl,
    String? ctaLabel,
    String? ctaUrl,
    int? position,
    bool? enabled,
    String? status,
    int? reportCount,
    String? slotType,
    String? actionType,
  }) {
    return OwnerAdCreative(
      id: id ?? this.id,
      chatId: chatId ?? this.chatId,
      ownerTg: ownerTg ?? this.ownerTg,
      title: title ?? this.title,
      text: text ?? this.text,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      ctaLabel: ctaLabel ?? this.ctaLabel,
      ctaUrl: ctaUrl ?? this.ctaUrl,
      position: position ?? this.position,
      enabled: enabled ?? this.enabled,
      status: status ?? this.status,
      reportCount: reportCount ?? this.reportCount,
      slotType: slotType ?? this.slotType,
      actionType: actionType ?? this.actionType,
    );
  }
}
