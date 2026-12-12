//
//  inline_query_store.dart
//
//  Resolves inline-capable bots and fetches getInlineQueryResults for the
//  composer (@bot query) and Switch Inline button flows.
//

import 'dart:typed_data';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

enum InlineQueryItemKind {
  article,
  game,
  photo,
  animation,
  video,
  document,
  sticker,
  audio,
  voice,
  other,
}

class InlineBotInfo {
  const InlineBotInfo({
    required this.userId,
    required this.username,
    this.placeholder = '',
    this.photo,
    this.displayName = '',
  });

  final int userId;
  final String username;
  final String placeholder;
  final TdFileRef? photo;
  final String displayName;
}

class InlineQueryItem {
  const InlineQueryItem({
    required this.queryId,
    required this.resultId,
    required this.kind,
    this.title = '',
    this.description = '',
    this.thumb,
    this.videoThumb,
  });

  final int queryId;
  final String resultId;
  final InlineQueryItemKind kind;
  final String title;
  final String description;
  final TdFileRef? thumb;
  final TdFileRef? videoThumb;

  bool get hasMediaThumb => thumb != null || videoThumb != null;
}

class InlineQueryPage {
  const InlineQueryPage({
    required this.queryId,
    required this.items,
    this.nextOffset = '',
  });

  final int queryId;
  final List<InlineQueryItem> items;
  final String nextOffset;
}

class InlineQueryStore {
  InlineQueryStore._();
  static final InlineQueryStore shared = InlineQueryStore._();

  final Map<String, InlineBotInfo> _botByUsername = {};
  final Map<int, InlineBotInfo> _botById = {};

  Future<InlineBotInfo?> resolveBot(String username) async {
    final key = username.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    if (key.isEmpty) return null;
    final cached = _botByUsername[key];
    if (cached != null) return cached;
    try {
      final chat = await TdClient.shared.query({
        '@type': 'searchPublicChat',
        'username': key,
      });
      final type = chat.obj('type');
      final userId = type?.type == 'chatTypePrivate'
          ? type?.int64('user_id')
          : chat.int64('id');
      if (userId == null || userId == 0) return null;
      return resolveBotById(userId);
    } catch (_) {
      return null;
    }
  }

  Future<InlineBotInfo?> resolveBotById(int userId) async {
    if (userId <= 0) return null;
    final cached = _botById[userId];
    if (cached != null) return cached;
    try {
      final user = await TdClient.shared.query({
        '@type': 'getUser',
        'user_id': userId,
      });
      final botType = user.obj('type');
      if (botType?.type != 'userTypeBot') return null;
      if (!(botType?.boolean('is_inline') ?? false)) return null;
      final username = TDParse.primaryUsername(user);
      if (username.isEmpty) return null;
      final info = InlineBotInfo(
        userId: userId,
        username: username,
        placeholder: (botType?.str('inline_query_placeholder') ?? '').trim(),
        photo: TDParse.smallPhoto(user.obj('profile_photo')),
        displayName: TDParse.userName(user),
      );
      _botById[userId] = info;
      _botByUsername[username.toLowerCase()] = info;
      return info;
    } catch (_) {
      return null;
    }
  }

  Future<List<InlineBotInfo>> topInlineBots({int limit = 12}) async {
    try {
      final result = await TdClient.shared.query({
        '@type': 'getTopChats',
        'category': {'@type': 'topChatCategoryInlineBots'},
        'limit': limit,
      });
      final out = <InlineBotInfo>[];
      for (final chatId in result.int64Array('chat_ids') ?? const <int>[]) {
        try {
          final chat = await TdClient.shared.query({
            '@type': 'getChat',
            'chat_id': chatId,
          });
          final type = chat.obj('type');
          final userId = type?.type == 'chatTypePrivate'
              ? type?.int64('user_id')
              : null;
          if (userId == null) continue;
          final bot = await resolveBotById(userId);
          if (bot != null) out.add(bot);
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<InlineQueryPage?> fetch({
    required int botUserId,
    required int chatId,
    required String query,
    String offset = '',
  }) async {
    try {
      final result = await TdClient.shared.query({
        '@type': 'getInlineQueryResults',
        'bot_user_id': botUserId,
        'chat_id': chatId,
        'query': query,
        'offset': offset,
      });
      final queryId = result.int64('inline_query_id');
      if (queryId == null) return null;
      final items = <InlineQueryItem>[];
      for (final raw
          in result.objects('results') ?? const <Map<String, dynamic>>[]) {
        final item = parseResult(raw, queryId);
        if (item != null) items.add(item);
      }
      return InlineQueryPage(
        queryId: queryId,
        items: items,
        nextOffset: result.str('next_offset')?.trim() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  InlineQueryItem? parseResult(Map<String, dynamic> raw, int queryId) {
    final resultId = raw.str('id');
    if (resultId == null || resultId.isEmpty) return null;
    final type = raw.type ?? '';
    final title = (raw.str('title') ?? '').trim();
    final description = (raw.str('description') ?? '').trim();

    switch (type) {
      case 'inlineQueryResultGame':
        final game = TDParse.gameAttachment({
          '@type': 'messageGame',
          'game': raw['game'],
        });
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.game,
          title: game?.title ?? title,
          description: game?.description ?? description,
          thumb: game?.cover.image,
        );
      case 'inlineQueryResultArticle':
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.article,
          title: title.isEmpty ? 'Article' : title,
          description: description,
          thumb: _thumbnail(raw.obj('thumbnail')),
        );
      case 'inlineQueryResultPhoto':
      case 'inlineQueryResultCachedPhoto':
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.photo,
          title: title,
          description: description,
          thumb:
              _thumbnail(raw.obj('thumbnail')) ??
              _photoThumb(raw.obj('photo')) ??
              TDParse.fileRef(raw.obj('photo')),
        );
      case 'inlineQueryResultAnimation':
      case 'inlineQueryResultCachedAnimation':
        final anim = raw.obj('animation');
        final thumbs = _splitThumb(
          anim?.obj('thumbnail') ?? raw.obj('thumbnail'),
          TDParse.decodeMiniThumb(anim?.obj('minithumbnail')),
        );
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.animation,
          title: title,
          description: description,
          thumb: thumbs.still,
          videoThumb: thumbs.video,
        );
      case 'inlineQueryResultVideo':
      case 'inlineQueryResultCachedVideo':
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.video,
          title: title.isEmpty ? 'Video' : title,
          description: description,
          thumb:
              _thumbnail(raw.obj('thumbnail')) ??
              _thumbnail(raw.obj('video')?.obj('thumbnail')),
        );
      case 'inlineQueryResultDocument':
      case 'inlineQueryResultCachedDocument':
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.document,
          title: title.isEmpty
              ? (raw.obj('document')?.str('file_name') ?? 'File')
              : title,
          description: description,
          thumb:
              _thumbnail(raw.obj('thumbnail')) ??
              _thumbnail(raw.obj('document')?.obj('thumbnail')),
        );
      case 'inlineQueryResultSticker':
      case 'inlineQueryResultCachedSticker':
        final sticker = raw.obj('sticker');
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.sticker,
          title: title.isEmpty ? (sticker?.str('emoji') ?? 'Sticker') : title,
          thumb:
              _thumbnail(sticker?.obj('thumbnail')) ??
              TDParse.fileRef(sticker?.obj('sticker')),
        );
      case 'inlineQueryResultAudio':
      case 'inlineQueryResultCachedAudio':
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.audio,
          title: title.isEmpty ? 'Audio' : title,
          description: description,
        );
      case 'inlineQueryResultVoiceNote':
      case 'inlineQueryResultCachedVoiceNote':
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.voice,
          title: title.isEmpty ? 'Voice' : title,
          description: description,
        );
      default:
        return InlineQueryItem(
          queryId: queryId,
          resultId: resultId,
          kind: InlineQueryItemKind.other,
          title: title.isEmpty
              ? type.replaceFirst('inlineQueryResult', '')
              : title,
          description: description,
          thumb: _thumbnail(raw.obj('thumbnail')),
        );
    }
  }

  TdFileRef? _thumbnail(Map<String, dynamic>? thumbnail) {
    if (thumbnail == null) return null;
    return TDParse.fileRef(thumbnail.obj('file'));
  }

  TdFileRef? _photoThumb(Map<String, dynamic>? photo) {
    if (photo == null) return null;
    return TDParse.smallPhoto(photo) ?? TDParse.fileRef(photo);
  }

  ({TdFileRef? still, TdFileRef? video}) _splitThumb(
    Map<String, dynamic>? thumbnail,
    Uint8List? mini,
  ) {
    if (thumbnail == null) {
      return (
        still: mini != null ? TdFileRef(id: 0, miniThumb: mini) : null,
        video: null,
      );
    }
    final fmt = thumbnail.obj('format')?.type ?? '';
    final ref = TDParse.fileRef(thumbnail.obj('file'), miniThumb: mini);
    if (ref == null) {
      return (
        still: mini != null ? TdFileRef(id: 0, miniThumb: mini) : null,
        video: null,
      );
    }
    if (fmt == 'thumbnailFormatMpeg4') {
      return (still: null, video: ref);
    }
    return (still: ref, video: null);
  }
}
