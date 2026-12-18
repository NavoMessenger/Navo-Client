//
//  resource_meta.dart
//
//  条目头像与人数元数据：频道订阅数、群成员/在线数、Bot 月活。
//  通过 TDLib 实时解析（公开资源 searchPublicChat、私密资源邀请链接、
//  Bot 取 getUser 的 active_user_count），10 分钟缓存，按条目共享。
//

import 'package:flutter/foundation.dart';

import '../chat/telegram_link_parser.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import 'resource_catalog.dart';

class ResourceEntryMeta {
  const ResourceEntryMeta({
    this.photo,
    this.memberCount,
    this.onlineCount,
    this.botMau,
    this.chatId,
  });

  final TdFileRef? photo;

  /// 频道订阅数 / 群成员数。
  final int? memberCount;

  /// 群在线人数（可能缺失）。
  final int? onlineCount;

  /// 机器人月活跃人数。
  final int? botMau;

  /// 已解析的 chat id：点击“加入”时直接复用，避免再次 searchPublicChat
  /// 触发 Telegram 限流（429）。
  final int? chatId;
}

class ResourceMetaStore extends ChangeNotifier {
  ResourceMetaStore._();

  static final ResourceMetaStore shared = ResourceMetaStore._();

  final Map<String, ResourceEntryMeta> _cache = {};
  final Map<String, DateTime> _loadedAt = {};
  static const _ttl = Duration(minutes: 10);

  /// 并发上限 + 节流：广场列表会滚动请求头像，过多 searchPublicChat 会
  /// 触发 Telegram 429 限流。
  static const _maxConcurrent = 2;
  static const _resolveDelay = Duration(milliseconds: 200);

  /// 时间窗口内最多解析的条目数（头像/人数非刚需，超出则跳过）。
  static const _windowLimit = 20;
  static const _window = Duration(minutes: 5);
  int _resolvedInWindow = 0;
  DateTime _windowStart = DateTime.now();
  int _inFlight = 0;
  final Set<String> _pending = {};

  ResourceEntryMeta? metaFor(String id) => _cache[id];

  /// 清除单条目缓存（认领回写 chat_id 后强制刷新）。
  void clear({required String entryId}) {
    _cache.remove(entryId);
    _loadedAt.remove(entryId);
  }

  Future<ResourceEntryMeta?> load(ResourceEntry entry) async {
    final now = DateTime.now();
    if (now.difference(_windowStart) >= _window) {
      _windowStart = now;
      _resolvedInWindow = 0;
    }
    final cached = _cache[entry.id];
    if (cached != null && now.difference(_loadedAt[entry.id] ?? now) < _ttl) {
      return cached;
    }
    if (_resolvedInWindow >= _windowLimit) {
      // 会话限流：头像/人数不是刚需，让位给“加入”查询。
      return null;
    }
    if (_pending.contains(entry.id)) {
      // 同一条目已在队列中：等它跑完，直接复用结果。
      while (_pending.contains(entry.id)) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      return _cache[entry.id];
    }
    // 无服务端解析的 chat_id：不再 searchPublicChat（429 根源）。
    // 头像显示首字母占位，等 chat-resolver 补齐后自动出现。
    if (entry.chatId == null || entry.chatId! == 0) {
      return null;
    }
    _pending.add(entry.id);
    try {
      while (_inFlight >= _maxConcurrent) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      _inFlight++;
      _resolvedInWindow++;
      await Future<void>.delayed(_resolveDelay);
      try {
        final meta = await _resolve(entry);
        _cache[entry.id] = meta;
        _loadedAt[entry.id] = DateTime.now();
        notifyListeners();
        return meta;
      } catch (_) {
        return null;
      } finally {
        _inFlight--;
      }
    } finally {
      _pending.remove(entry.id);
    }
  }

  Future<ResourceEntryMeta> _resolve(ResourceEntry entry) async {
    final invite = entry.inviteLink?.trim() ?? '';
    if (invite.isNotEmpty) {
      final info = await TdClient.shared.query({
        '@type': 'checkChatInviteLink',
        'invite_link': TelegramLinkParser.parse(invite)?.normalizedUrl ?? invite,
      });
      return ResourceEntryMeta(
        photo: TDParse.smallPhoto(info.obj('photo')),
        memberCount: info.integer('member_count'),
        onlineCount: info.integer('online_member_count'),
      );
    }

    // 频道/群人数由服务端从 t.me/s 预解析（verified_member_count），
    // 这里不再依赖 getChat（对未加入聊天是离线请求，本地无缓存即失败）。
    // 头像优先用服务端 avatar_url；本地已有聊天缓存时顺带用 TDLib 照片。
    if (entry.kind == ResourceKind.bot && entry.chatId != null) {
      try {
        final user = await TelegramEntityStore.shared.getUser(entry.chatId!);
        return ResourceEntryMeta(
          photo: TDParse.smallPhoto(user.obj('profile_photo')),
          botMau: TDParse.botActiveUserCount(user),
          chatId: entry.chatId,
        );
      } catch (_) {
        return ResourceEntryMeta(chatId: entry.chatId);
      }
    }
    if (entry.chatId != null && entry.chatId! > 0) {
      try {
        final chat = await TelegramEntityStore.shared.getChat(entry.chatId!);
        final photo = TDParse.smallPhoto(chat.obj('photo'));
        if (photo != null) {
          return ResourceEntryMeta(
            photo: photo,
            chatId: entry.chatId,
          );
        }
      } catch (_) {
        // 未加入/无本地缓存：保持首字母占位，等服务端 avatar_url 补齐。
      }
    }
    return ResourceEntryMeta(chatId: entry.chatId);
  }
}
