import 'dart:async';

//
//  owner_ad_controller.dart
//
//  Per-chat owner-ad creative cache + rotation. Scoped to one chat, mirrors
//  ChannelNativeAdLoader's per-chat instance rule.
//

import 'package:flutter/foundation.dart';

import '../plus/plus_entitlement_store.dart';
import 'ad_config.dart';

import 'owner_ad_api.dart';
import 'owner_ad_creative.dart';

/// 位点常量。
abstract final class OwnerAdSlot {
  static const banner = 'banner';
  static const feed = 'feed';
  static const interstitial = 'interstitial';
  static const bottom = 'bottom';

  static const all = [banner, feed, interstitial, bottom];
}

/// 某聊天可新建的位点（右上角「新建广告」/ 编辑器位点 chips）：
/// 信息流广告仅频道支持，群/Bot 不提供；底部按钮走批量编辑，不在此列。
List<String> ownerAdCreatableSlots({required bool isChannel}) => [
  OwnerAdSlot.banner,
  if (isChannel) OwnerAdSlot.feed,
  OwnerAdSlot.interstitial,
];

/// 过滤某位点的启用创意（纯函数，可单测）。
List<OwnerAdCreative> ownerAdsForSlotType(
  List<OwnerAdCreative> creatives,
  String slotType,
) {
  return [
    for (final c in creatives)
      if (c.enabled && c.isActive && c.slotType == slotType) c,
  ];
}

/// 按位点 + 槽位索引取启用创意（纯函数）：索引从 0 开始，越界返回 null，
/// 不循环（底部按钮等列表式位点要求每个创意只展示一次）。
OwnerAdCreative? ownerAdForSlotType(
  List<OwnerAdCreative> creatives,
  String slotType,
  int slot,
) {
  final enabled = ownerAdsForSlotType(creatives, slotType);
  if (enabled.isEmpty || slot < 0 || slot >= enabled.length) return null;
  return enabled[slot];
}

/// 位点级会话轮播纯函数：按会话索引取启用创意（拖拽顺序循环）。
OwnerAdCreative? nextForSlotType(
  List<OwnerAdCreative> creatives,
  String slotType,
  int sessionIndex,
) {
  final enabled = ownerAdsForSlotType(creatives, slotType);
  if (enabled.isEmpty || sessionIndex < 0) return null;
  return enabled[sessionIndex % enabled.length];
}

class OwnerAdController extends ChangeNotifier {
  OwnerAdController(this.chatId) {
    PlusEntitlementStore.shared.addListener(_plusChanged);
  }
  bool _closed = false;
  void _plusChanged() {
    if (!AdConfig.ownerAdsEnabled) {
      _creatives = const [];
      _loadedAt = null;
    } else {
      unawaited(ensureLoaded());
    }
    notifyListeners();
  }

  @override
  void dispose() {
    PlusEntitlementStore.shared.removeListener(_plusChanged);
    _closed = true;
    super.dispose();
  }

  final int chatId;

  static const Duration cacheTtl = Duration(minutes: 5);

  List<OwnerAdCreative> _creatives = const [];
  DateTime? _loadedAt;
  bool _loading = false;
  int _sessionIndex = 0;

  List<OwnerAdCreative> get creatives => _creatives;

  List<OwnerAdCreative> get enabledCreatives =>
      ownerAdEnabledCreatives(_creatives);

  bool get hasEnabled => enabledCreatives.isNotEmpty;

  List<OwnerAdCreative> enabledFor(String slotType) =>
      ownerAdsForSlotType(_creatives, slotType);

  bool hasEnabledFor(String slotType) => enabledFor(slotType).isNotEmpty;

  bool get loaded => _loadedAt != null;

  Future<void> ensureLoaded({bool force = false}) async {
    if (!OwnerAdApi.isConfigured || !AdConfig.ownerAdsEnabled) return;
    final fresh =
        _loadedAt != null &&
        !force &&
        DateTime.now().difference(_loadedAt!) < cacheTtl;
    if (fresh || _loading) return;
    _loading = true;
    try {
      final list = await OwnerAdApi.fetchCreatives(chatId);
      if (_closed || !AdConfig.ownerAdsEnabled) return;
      _creatives = list;
      _loadedAt = DateTime.now();
      notifyListeners();
    } catch (_) {
    } finally {
      _loading = false;
    }
  }

  void invalidate() {
    _loadedAt = null;
    notifyListeners();
  }

  /// 位点级会话轮播：每次调用返回下一条启用创意（拖拽顺序循环）。
  OwnerAdCreative? nextFor(String slotType) {
    final creative = nextForSlotType(_creatives, slotType, _sessionIndex);
    _sessionIndex++;
    return creative;
  }

  /// 位点 + 槽位索引取创意（底部按钮等列表式位点用，不循环）。
  OwnerAdCreative? forSlot(String slotType, int slotIndex) =>
      ownerAdForSlotType(_creatives, slotType, slotIndex);

  void resetSession() {
    _sessionIndex = 0;
  }
}

/// 过滤启用且未隐藏的创意（纯函数，可单测）。
List<OwnerAdCreative> ownerAdEnabledCreatives(List<OwnerAdCreative> creatives) {
  return [
    for (final c in creatives)
      if (c.enabled && c.isActive) c,
  ];
}
