//
//  owner_ad_api.dart
//
//  Supabase REST adapter for owner-defined chat ads. Reuses the resource
//  backend's Supabase instance, device identity and RPC conventions.
//

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../resource/resource_api.dart';
import '../tdlib/json_helpers.dart';
import 'owner_ad_creative.dart';

abstract final class OwnerAdApi {
  static bool get isConfigured => ResourceApi.isConfigured;

  static Map<String, String> _headers() => {
    'apikey': ResourceApi.anonKey!,
    'Authorization': 'Bearer ${ResourceApi.anonKey}',
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    if (ResourceApi.deviceId != null)
      'x-device-id': ResourceApi.deviceId!,
    if (ResourceApi.deviceSecret != null)
      'x-device-secret': ResourceApi.deviceSecret!,
  };

  /// 公开拉取：某聊天可展示的创意（active + enabled，按 position）。
  static Future<List<OwnerAdCreative>> fetchCreatives(int chatId) async {
    if (!isConfigured || chatId == 0) return const [];
    try {
      final raw = await ResourceApi.callRpc(
        'get_chat_ad_creatives',
        {'p_chat_id': chatId},
      );
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            OwnerAdCreative.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Owner 侧列表（含 disabled/hidden）。
  static Future<List<OwnerAdCreative>> listMine(
    int chatId,
    int ownerTg,
  ) async {
    if (!isConfigured || chatId == 0) return const [];
    try {
      final raw = await ResourceApi.callRpc('list_my_chat_ad_creatives', {
        'p_chat_id': chatId,
        'p_owner_tg': ownerTg,
      });
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            OwnerAdCreative.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> _ok(String fn, Map<String, Object?> params) async {
    if (!isConfigured) return false;
    try {
      final raw = await ResourceApi.callRpc(fn, params);
      return raw is Map<String, dynamic> && raw['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> reportCreative(
    int id, {
    String reason = '',
    String reporter = '',
  }) =>
      _ok('report_ad_creative', {
        'p_creative_id': id,
        'p_reason': reason,
        'p_reporter': reporter,
      });

  /// 保存创意；返回服务端 id（新建）或 null（失败）。
  static Future<int?> saveCreative(OwnerAdCreative creative) async {
    if (!isConfigured) return null;
    try {
      final raw = await ResourceApi.callRpc(
        'upsert_chat_ad_creative',
        creative.toUpsertJson(),
      );
      if (raw is! Map<String, dynamic> || raw['ok'] != true) return null;
      final id = raw.int64('id');
      return id;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> deleteCreative(int id, int ownerTg) =>
      _ok('delete_chat_ad_creative', {'p_id': id, 'p_owner_tg': ownerTg});

  static Future<bool> reorder(
    int chatId,
    int ownerTg,
    String slotType,
    List<int> orderedIds,
  ) =>
      _ok('reorder_chat_ad_creatives', {
        'p_chat_id': chatId,
        'p_owner_tg': ownerTg,
        'p_slot_type': slotType,
        'p_ordered_ids': orderedIds,
      });

  static Future<bool> toggle(int id, int ownerTg, bool enabled) =>
      _ok('toggle_chat_ad_creative', {
        'p_id': id,
        'p_owner_tg': ownerTg,
        'p_enabled': enabled,
      });

  /// 上传广告图片到 ad-media 桶，返回公开 URL（失败返回 null）。
  static Future<String?> uploadImage(Uint8List bytes, String mime) async {
    final base = ResourceApi.baseUrl;
    if (!isConfigured || base == null || bytes.isEmpty) return null;
    try {
      final response = await http
          .post(
            Uri.parse('$base/functions/v1/media-upload'),
            headers: _headers(),
            body: jsonEncode({
              'data': base64Encode(bytes),
              'mime': mime,
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) return null;
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic> || raw['ok'] != true) return null;
      final url = raw['url'] as String?;
      return (url == null || url.isEmpty) ? null : url;
    } catch (_) {
      return null;
    }
  }
}
