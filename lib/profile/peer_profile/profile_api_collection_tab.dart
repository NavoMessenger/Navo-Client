import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/navo_router.dart';
import '../../chat/full_image_viewer.dart';
import '../../components/app_icons.dart';
import '../../components/auto_pagination_trigger.dart';
import '../../components/desktop.dart';
import '../../components/modern_ui.dart';
import '../../components/navo_feedback.dart';
import '../../components/photo_avatar.dart';
import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../moments/story_viewer_view.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../tdlib/telegram_entity_store.dart';
import '../../theme/app_theme.dart';
import 'profile_tab_presence.dart';
import 'similar_channels_tab.dart';

/// getBotSimilarBots returns users.user_ids, ordered by relevance.
Future<List<Map<String, dynamic>>> resolveSimilarBots(
  Map<String, dynamic> response,
  Future<Map<String, dynamic>> Function(int) getUser,
) async {
  final ids =
      response.int64Array('user_ids') ?? response.int64Array('bot_user_ids');
  if (ids == null) return response.objects('users') ?? const [];
  final users = await Future.wait(
    ids.where((id) => id > 0).toSet().map((id) async {
      try {
        final user = await getUser(id);
        if (user.int64('id') == id && user.obj('type')?.type == 'userTypeBot')
          return user;
      } catch (_) {
        // One unavailable bot must not hide the rest of the recommendations.
      }
      return null;
    }),
  );
  final resolved = users.whereType<Map<String, dynamic>>().toList();
  if (ids.isNotEmpty && resolved.isEmpty) throw StateError('No bots resolved');
  return resolved;
}

@immutable
class ProfileStoryTileModel {
  const ProfileStoryTileModel({
    required this.storyId,
    required this.image,
    required this.isVideo,
    required this.durationSeconds,
    required this.viewCount,
    required this.caption,
    required this.width,
    required this.height,
  });

  factory ProfileStoryTileModel.fromTd(Map<String, dynamic> story) {
    final content = story.obj('content');
    final miniThumb = TDParse.decodeMiniThumb(
      content?.type == 'storyContentPhoto'
          ? content?.obj('photo')?.obj('minithumbnail')
          : (content?.obj('video') ?? content?.obj('alternative_video'))?.obj(
              'minithumbnail',
            ),
    );
    TdFileRef? image;
    var width = 0;
    var height = 0;
    var durationSeconds = 0;
    final isVideo = content?.type == 'storyContentVideo';
    if (content?.type == 'storyContentPhoto') {
      final sizes = content?.obj('photo')?.objects('sizes') ?? const [];
      final selected = _profileStoryPhotoSize(sizes);
      image = TDParse.fileRef(selected?.obj('photo'), miniThumb: miniThumb);
      if (image == null && miniThumb != null) {
        image = TdFileRef(id: 0, miniThumb: miniThumb);
      }
      width = selected?.integer('width') ?? 0;
      height = selected?.integer('height') ?? 0;
    } else if (isVideo) {
      final primaryVideo = content?.obj('video');
      final alternativeVideo = content?.obj('alternative_video');
      final video = primaryVideo ?? alternativeVideo;
      final thumbnail =
          primaryVideo?.obj('thumbnail')?.obj('file') ??
          alternativeVideo?.obj('thumbnail')?.obj('file');
      image = TDParse.fileRef(thumbnail, miniThumb: miniThumb);
      if (image == null && miniThumb != null) {
        image = TdFileRef(id: 0, miniThumb: miniThumb);
      }
      width = video?.integer('width') ?? 0;
      height = video?.integer('height') ?? 0;
      durationSeconds = (video?.dbl('duration') ?? 0).ceil();
    }
    final interaction = story.obj('interaction_info');
    return ProfileStoryTileModel(
      storyId: _profileStoryId(story),
      image: image,
      isVideo: isVideo,
      durationSeconds: durationSeconds,
      viewCount: interaction == null
          ? null
          : interaction.integer('view_count') ?? 0,
      caption: story.obj('caption')?.str('text') ?? '',
      width: width,
      height: height,
    );
  }

  final int storyId;
  final TdFileRef? image;
  final bool isVideo;
  final int durationSeconds;
  final int? viewCount;
  final String caption;
  final int width;
  final int height;
}

/// Bot previews contain StoryContent but have no story/message identifier.
class BotMediaPreview {
  const BotMediaPreview(this.tile, this.image, this.video);

  final ProfileStoryTileModel tile;
  final TdFileRef image;
  final MediaViewerVideo? video;

  static List<BotMediaPreview> fromResponse(Map<String, dynamic> response) {
    for (final key in botPreviewKeys) {
      final rows = response.objects(key);
      if (rows == null || rows.isEmpty) continue;
      return rows.map(_parse).whereType<BotMediaPreview>().toList();
    }
    return const [];
  }

  static BotMediaPreview? _parse(Map<String, dynamic> row) {
    final content = row.obj('content');
    final tile = ProfileStoryTileModel.fromTd(row);
    if (content?.type == 'storyContentPhoto') {
      final sizes = content
          ?.obj('photo')
          ?.objects('sizes')
          ?.where((size) => (size.obj('photo')?.int64('id') ?? 0) > 0)
          .toList();
      if (sizes == null || sizes.isEmpty) return null;
      final best = TDParse.bestPhotoSize(sizes);
      final image = TDParse.fileRef(
        best.obj('photo'),
        miniThumb: tile.image?.miniThumb,
        thumbnail: tile.image,
      );
      return image == null ? null : BotMediaPreview(tile, image, null);
    }
    if (!tile.isVideo) return null;
    final file =
        TDParse.fileRef(content?.obj('video')?.obj('video')) ??
        TDParse.fileRef(content?.obj('alternative_video')?.obj('video'));
    if (file == null || file.id <= 0) return null;
    final poster = tile.image ?? TdFileRef(id: 0);
    final video = MediaViewerVideo(
      file: file,
      message: ChatMessage(
        id: 0,
        isOutgoing: false,
        text: '',
        date: row.integer('date') ?? 0,
        contentType: 'messageVideo',
        image: poster,
        imageWidth: tile.width,
        imageHeight: tile.height,
        video: file,
        videoDuration: tile.durationSeconds,
      ),
    );
    return BotMediaPreview(tile, poster, video);
  }
}

@immutable
class ProfileStoryPageResult {
  const ProfileStoryPageResult({
    required this.items,
    required this.tiles,
    required this.totalCount,
    required this.hasMore,
  });

  final List<Map<String, dynamic>> items;
  final List<ProfileStoryTileModel> tiles;
  final int? totalCount;
  final bool hasMore;
}

int _profileStoryId(Map<String, dynamic> story) =>
    story.int64('id') ?? story.int64('story_id') ?? 0;

@visibleForTesting
ProfileStoryPageResult mergeProfileStoryPage({
  required List<Map<String, dynamic>> currentItems,
  required List<ProfileStoryTileModel> currentTiles,
  required List<Map<String, dynamic>> incoming,
  required int cursor,
  required bool append,
  int? totalCount,
  int? previousTotalCount,
}) {
  final merged = append
      ? List<Map<String, dynamic>>.of(currentItems)
      : <Map<String, dynamic>>[];
  final positions = <int, int>{
    for (var i = 0; i < merged.length; i++)
      if (_profileStoryId(merged[i]) != 0) _profileStoryId(merged[i]): i,
  };
  for (final story in incoming) {
    final id = _profileStoryId(story);
    if (id == 0) continue;
    final existing = positions[id];
    if (existing == null) {
      positions[id] = merged.length;
      merged.add(story);
    } else {
      merged[existing] = story;
    }
  }

  final previousItems = <int, Map<String, dynamic>>{
    for (final item in currentItems)
      if (_profileStoryId(item) != 0) _profileStoryId(item): item,
  };
  final previousTiles = <int, ProfileStoryTileModel>{
    for (final tile in currentTiles) tile.storyId: tile,
  };
  final tiles = [
    for (final story in merged)
      if (identical(previousItems[_profileStoryId(story)], story))
        previousTiles[_profileStoryId(story)] ??
            ProfileStoryTileModel.fromTd(story)
      else
        ProfileStoryTileModel.fromTd(story),
  ];
  final effectiveTotal = totalCount ?? previousTotalCount;
  final nextCursor = merged.isEmpty ? 0 : _profileStoryId(merged.last);
  final hasMore =
      incoming.isNotEmpty &&
      nextCursor != 0 &&
      nextCursor != cursor &&
      !(effectiveTotal != null &&
          effectiveTotal > 0 &&
          merged.length >= effectiveTotal);
  return ProfileStoryPageResult(
    items: merged,
    tiles: tiles,
    totalCount: effectiveTotal,
    hasMore: hasMore,
  );
}

Map<String, dynamic>? _profileStoryPhotoSize(List<Map<String, dynamic>> sizes) {
  if (sizes.isEmpty) return null;
  const targetSide = 360;
  final usable = sizes.where((size) => size.obj('photo') != null).toList();
  if (usable.isEmpty) return null;
  usable.sort((a, b) {
    final aWidth = a.integer('width') ?? 0;
    final bWidth = b.integer('width') ?? 0;
    final aEnough = aWidth >= targetSide;
    final bEnough = bWidth >= targetSide;
    if (aEnough != bEnough) return aEnough ? -1 : 1;
    return aEnough ? aWidth.compareTo(bWidth) : bWidth.compareTo(aWidth);
  });
  return usable.first;
}

@visibleForTesting
int profileStoryGridColumnCount(double width) =>
    (width / 116).floor().clamp(3, 10);

@visibleForTesting
String profileStoryDurationLabel(int seconds) {
  final safe = math.max(0, seconds);
  final hours = safe ~/ 3600;
  final minutes = (safe % 3600) ~/ 60;
  final remaining = safe % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${remaining.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${remaining.toString().padLeft(2, '0')}';
}

@visibleForTesting
String profileStoryCompactCount(int count) {
  if (count < 1000) return '$count';
  if (count < 10000) return _profileStoryCompactDecimal(count / 1000, 'K');
  if (count < 1000000) return '${count ~/ 1000}K';
  return _profileStoryCompactDecimal(count / 1000000, 'M');
}

String _profileStoryCompactDecimal(double value, String suffix) {
  final text = value.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}$suffix';
}

/// Small, lazy collection used by profile-only TDLib APIs.  Keeping these
/// APIs out of [SharedMediaView] prevents its message-search state from being
/// conflated with stories, bot previews, saved-message topics and discovery.
class ProfileApiCollectionTab extends StatefulWidget {
  const ProfileApiCollectionTab.stories({super.key, required this.chatId})
    : kind = ProfileApiCollectionKind.stories,
      userId = 0;

  const ProfileApiCollectionTab.botPreviews({super.key, required this.userId})
    : kind = ProfileApiCollectionKind.botPreviews,
      chatId = 0;

  const ProfileApiCollectionTab.savedMessages({super.key, required this.chatId})
    : kind = ProfileApiCollectionKind.savedMessages,
      userId = 0;

  const ProfileApiCollectionTab.similarChannels({
    super.key,
    required this.chatId,
  }) : kind = ProfileApiCollectionKind.similarChannels,
       userId = 0;

  const ProfileApiCollectionTab.similarBots({super.key, required this.userId})
    : kind = ProfileApiCollectionKind.similarBots,
      chatId = 0;

  final ProfileApiCollectionKind kind;
  final int chatId;
  final int userId;

  @override
  State<ProfileApiCollectionTab> createState() =>
      _ProfileApiCollectionTabState();
}

enum ProfileApiCollectionKind {
  stories,
  botPreviews,
  savedMessages,
  similarChannels,
  similarBots,
}

class _ProfileApiCollectionTabState extends State<ProfileApiCollectionTab> {
  bool _loading = true;
  bool _failed = false;
  List<Map<String, dynamic>> _items = const [];
  List<ProfileStoryTileModel> _storyTiles = const [];
  List<BotMediaPreview> _previews = const [];
  int _requestGeneration = 0;
  int? _storyTotalCount;
  bool _storyHasMore = true;
  bool _storyLoadingMore = false;
  bool _storyLoadMoreFailed = false;
  StreamSubscription<Map<String, dynamic>>? _updates;

  @override
  void initState() {
    super.initState();
    _updates = TdClient.shared.subscribe().listen(_handleUpdate);
    if (widget.kind == ProfileApiCollectionKind.stories) {
      _reloadStories();
    } else {
      _load();
    }
  }

  @override
  void didUpdateWidget(ProfileApiCollectionTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind == widget.kind &&
        oldWidget.chatId == widget.chatId &&
        oldWidget.userId == widget.userId) {
      return;
    }
    _requestGeneration++;
    _items = const [];
    _previews = const [];
    _storyTiles = const [];
    _storyTotalCount = null;
    _storyHasMore = true;
    _storyLoadingMore = false;
    _storyLoadMoreFailed = false;
    if (widget.kind == ProfileApiCollectionKind.stories) {
      _reloadStories();
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _requestGeneration++;
    _updates?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.kind == ProfileApiCollectionKind.similarChannels) return;
    final generation = ++_requestGeneration;
    final accountSlot = TdClient.shared.activeSlot;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await TdClient.shared.query(_request());
      if (!mounted ||
          generation != _requestGeneration ||
          accountSlot != TdClient.shared.activeSlot) {
        return;
      }
      final bots = widget.kind == ProfileApiCollectionKind.similarBots
          ? await resolveSimilarBots(result, TelegramEntityStore.shared.getUser)
          : null;
      if (!mounted ||
          generation != _requestGeneration ||
          accountSlot != TdClient.shared.activeSlot)
        return;
      setState(() {
        if (widget.kind == ProfileApiCollectionKind.botPreviews) {
          _previews = BotMediaPreview.fromResponse(result);
        } else {
          _items = bots ?? _itemsFrom(result);
        }
        _loading = false;
      });
    } catch (_) {
      if (!mounted ||
          generation != _requestGeneration ||
          accountSlot != TdClient.shared.activeSlot) {
        return;
      }
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Map<String, dynamic> _request() => switch (widget.kind) {
    ProfileApiCollectionKind.stories => throw StateError(
      'Stories use the paginated request path.',
    ),
    ProfileApiCollectionKind.botPreviews => {
      '@type': 'getBotMediaPreviews',
      'bot_user_id': widget.userId,
    },
    ProfileApiCollectionKind.savedMessages => {
      '@type': 'loadSavedMessagesTopics',
      'limit': 100,
    },
    ProfileApiCollectionKind.similarChannels => throw StateError(
      'Similar channels use the entity loader.',
    ),
    ProfileApiCollectionKind.similarBots => {
      '@type': 'getBotSimilarBots',
      'bot_user_id': widget.userId,
    },
  };

  List<Map<String, dynamic>> _itemsFrom(Map<String, dynamic> result) {
    final items = switch (widget.kind) {
      ProfileApiCollectionKind.stories => const <Map<String, dynamic>>[],
      ProfileApiCollectionKind.botPreviews => const <Map<String, dynamic>>[],
      ProfileApiCollectionKind.savedMessages => result.objects('topics')?.where(
        (topic) {
          final type = topic.obj('type');
          return type?.type == 'savedMessagesTopicTypeSavedFromChat' &&
              type?.int64('chat_id') == widget.chatId;
        },
      ).toList(),
      ProfileApiCollectionKind.similarChannels =>
        const <Map<String, dynamic>>[],
      ProfileApiCollectionKind.similarBots => throw StateError(
        'Resolve bot users first',
      ),
    };
    return items ?? const [];
  }

  void _reloadStories() {
    final generation = ++_requestGeneration;
    setState(() {
      _items = const [];
      _storyTiles = const [];
      _loading = true;
      _failed = false;
      _storyTotalCount = null;
      _storyHasMore = true;
      _storyLoadingMore = false;
      _storyLoadMoreFailed = false;
    });
    unawaited(_loadStories(generation: generation, append: false));
  }

  Future<void> _loadMoreStories() async {
    if (widget.kind != ProfileApiCollectionKind.stories ||
        !_storyHasMore ||
        _storyLoadingMore ||
        _loading) {
      return;
    }
    setState(() {
      _storyLoadingMore = true;
      _storyLoadMoreFailed = false;
    });
    await _loadStories(generation: _requestGeneration, append: true);
  }

  Future<void> _loadStories({
    required int generation,
    required bool append,
  }) async {
    final cursor = append && _items.isNotEmpty
        ? _profileStoryId(_items.last)
        : 0;
    final accountSlot = TdClient.shared.activeSlot;
    try {
      final result = await TdClient.shared.query({
        '@type': 'getChatPostedToChatPageStories',
        'chat_id': widget.chatId,
        'from_story_id': cursor,
        'limit': 60,
      });
      if (!mounted ||
          generation != _requestGeneration ||
          accountSlot != TdClient.shared.activeSlot) {
        return;
      }
      final incoming = result.objects('stories') ?? const [];
      final total = result.integer('total_count');
      final page = mergeProfileStoryPage(
        currentItems: _items,
        currentTiles: _storyTiles,
        incoming: incoming,
        cursor: cursor,
        append: append,
        totalCount: total,
        previousTotalCount: _storyTotalCount,
      );
      setState(() {
        _items = page.items;
        _storyTiles = page.tiles;
        _storyTotalCount = page.totalCount;
        _storyHasMore = page.hasMore;
        _loading = false;
        _failed = false;
        _storyLoadingMore = false;
        _storyLoadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted ||
          generation != _requestGeneration ||
          accountSlot != TdClient.shared.activeSlot) {
        return;
      }
      setState(() {
        _loading = false;
        _failed = !append;
        _storyLoadingMore = false;
        _storyLoadMoreFailed = append;
      });
    }
  }

  void _handleUpdate(Map<String, dynamic> update) {
    if (!mounted || widget.kind != ProfileApiCollectionKind.stories) return;
    final posterChatId = update.int64('story_poster_chat_id') ?? 0;
    if (posterChatId != widget.chatId) return;
    if (update.type == 'updateStoryDeleted') {
      final storyId = update.int64('story_id') ?? 0;
      if (storyId == 0 ||
          !_items.any((item) => _profileStoryId(item) == storyId)) {
        return;
      }
      setState(() {
        final index = _items.indexWhere(
          (item) => _profileStoryId(item) == storyId,
        );
        final nextItems = List<Map<String, dynamic>>.of(_items);
        final nextTiles = List<ProfileStoryTileModel>.of(_storyTiles);
        nextItems.removeAt(index);
        if (index < nextTiles.length) nextTiles.removeAt(index);
        _items = nextItems;
        _storyTiles = nextTiles;
        if (_storyTotalCount != null && _storyTotalCount! > 0) {
          _storyTotalCount = _storyTotalCount! - 1;
        }
      });
    } else if (update.type == 'updateStory') {
      final story = update.obj('story');
      final storyId = story == null ? 0 : _profileStoryId(story);
      final index = _items.indexWhere(
        (item) => _profileStoryId(item) == storyId,
      );
      if (story == null || storyId == 0 || index < 0) return;
      setState(() {
        final next = List<Map<String, dynamic>>.of(_items);
        if (story.boolean('is_posted_to_chat_page') == false) {
          next.removeAt(index);
          final nextTiles = List<ProfileStoryTileModel>.of(_storyTiles);
          if (index < nextTiles.length) nextTiles.removeAt(index);
          _storyTiles = nextTiles;
          if (_storyTotalCount != null && _storyTotalCount! > 0) {
            _storyTotalCount = _storyTotalCount! - 1;
          }
        } else {
          next[index] = story;
          final nextTiles = List<ProfileStoryTileModel>.of(_storyTiles);
          final tile = ProfileStoryTileModel.fromTd(story);
          if (index < nextTiles.length) {
            nextTiles[index] = tile;
          } else {
            nextTiles.add(tile);
          }
          _storyTiles = nextTiles;
        }
        _items = next;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.kind == ProfileApiCollectionKind.similarChannels) {
      return SimilarChannelsTab(chatId: widget.chatId);
    }
    if (_loading) return const Center(child: NavoBusyIndicator());
    if (_failed) {
      return Center(
        child: TextButton(
          onPressed: widget.kind == ProfileApiCollectionKind.stories
              ? _reloadStories
              : _load,
          child: Text(AppStrings.t(AppStringKeys.resourceCatalogRetry)),
        ),
      );
    }
    if (widget.kind == ProfileApiCollectionKind.botPreviews &&
        _previews.isNotEmpty) {
      return BotPreviewGrid(previews: _previews);
    }
    if (_items.isEmpty) {
      return const EmptyState(
        title: AppStringKeys.sharedMediaEmpty,
        icon: HeroAppIcons.images,
        compact: true,
      );
    }
    if (widget.kind == ProfileApiCollectionKind.stories) {
      return _storiesGrid(context);
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
      itemCount: _items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) => _item(context, _items[index]),
    );
  }

  Widget _storiesGrid(BuildContext context) {
    final stories = _storyTiles;
    final storyIds = stories
        .map((story) => story.storyId)
        .where((id) => id != 0)
        .toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = profileStoryGridColumnCount(constraints.maxWidth);
        final tileWidth =
            (constraints.maxWidth - math.max(0, columns - 1)) / columns;
        final paginationThreshold = 2 * (tileWidth / 0.73 + 1);
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (!_storyLoadMoreFailed &&
                notification.metrics.extentAfter <= paginationThreshold) {
              unawaited(_loadMoreStories());
            }
            return false;
          },
          child: CustomScrollView(
            key: PageStorageKey<String>('profile-stories-${widget.chatId}'),
            primary: true,
            slivers: [
              SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 1,
                  mainAxisSpacing: 1,
                  childAspectRatio: 0.73,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final story = stories[index];
                  final viewerIndex = storyIds.indexOf(story.storyId);
                  return _ProfileStoryTile(
                    key: ValueKey<int>(story.storyId),
                    story: story,
                    logicalWidth: tileWidth,
                    onTap: viewerIndex < 0
                        ? null
                        : () => NavoRouter.pushPage<void>(
                            context,
                            StoryViewerView(
                              chatId: widget.chatId,
                              storyIds: storyIds,
                              initialIndex: viewerIndex,
                            ),
                          ),
                  );
                }, childCount: stories.length),
              ),
              if (_storyHasMore || _storyLoadingMore || _storyLoadMoreFailed)
                SliverToBoxAdapter(
                  child: AutoPaginationTrigger(
                    hasMore: _storyHasMore,
                    loading: _storyLoadingMore,
                    failed: _storyLoadMoreFailed,
                    pageKey: stories.isEmpty ? 0 : stories.last.storyId,
                    onLoadMore: _loadMoreStories,
                    onRetry: () => unawaited(_loadMoreStories()),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ),
        );
      },
    );
  }

  Widget _item(BuildContext context, Map<String, dynamic> item) {
    final storyId = item.int64('id') ?? item.int64('story_id') ?? 0;
    final chatId = item.int64('chat_id') ?? 0;
    final userId = item.int64('user_id') ?? item.int64('id') ?? 0;
    if (widget.kind == ProfileApiCollectionKind.similarBots) {
      final name = TDParse.userName(item);
      final username = TDParse.primaryUsername(item);
      final details = [
        if (username.isNotEmpty) '@$username',
        TDParse.botMonthlyActiveUsersLabel(item),
      ].where((part) => part.isNotEmpty).join(' · ');
      return ListTile(
        leading: PhotoAvatar(
          title: name,
          photo: TDParse.smallPhoto(item.obj('profile_photo')),
        ),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: details.isEmpty
            ? null
            : Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Icon(NavoGlyph.next(context)),
        onTap: userId > 0 ? () => _openBot(context, userId, name) : null,
      );
    }
    final title =
        item.str('title') ??
        item.str('name') ??
        item.obj('caption')?.str('text') ??
        item.obj('type')?.str('@type') ??
        switch (widget.kind) {
          ProfileApiCollectionKind.stories => 'Story #$storyId',
          ProfileApiCollectionKind.botPreviews => throw StateError(
            'Bot previews use the media grid.',
          ),
          ProfileApiCollectionKind.savedMessages => 'Saved messages',
          ProfileApiCollectionKind.similarChannels => throw StateError(
            'Similar channels use resolved entity rows.',
          ),
          ProfileApiCollectionKind.similarBots => throw StateError(
            'Use bot rows',
          ),
        };
    return ListTile(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      tileColor: context.colors.card,
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: (widget.kind == ProfileApiCollectionKind.stories || chatId != 0)
          ? Icon(NavoGlyph.next(context))
          : null,
      onTap: widget.kind == ProfileApiCollectionKind.stories && storyId != 0
          ? () => NavoRouter.pushPage<void>(
              context,
              StoryViewerView(chatId: widget.chatId, storyIds: [storyId]),
            )
          : chatId != 0
          ? () => NavoRouter.openChatById(context, chatId: chatId, title: title)
          : null,
    );
  }

  Future<void> _openBot(BuildContext context, int userId, String title) async {
    final slot = TdClient.shared.activeSlot;
    final generation = _requestGeneration;
    try {
      final chat = await TdClient.shared.query({
        '@type': 'createPrivateChat',
        'user_id': userId,
        'force': false,
      });
      if (!context.mounted ||
          slot != TdClient.shared.activeSlot ||
          generation != _requestGeneration)
        return;
      final chatId = chat.int64('id') ?? 0;
      if (chatId != 0) {
        NavoRouter.openChatById(
          context,
          chatId: chatId,
          title: chat.str('title') ?? title,
        );
      }
    } catch (_) {
      if (context.mounted &&
          slot == TdClient.shared.activeSlot &&
          generation == _requestGeneration) {
        showToast(context, AppStringKeys.groupManagementLoadFailed);
      }
    }
  }
}

class BotPreviewGrid extends StatelessWidget {
  const BotPreviewGrid({super.key, required this.previews});
  final List<BotMediaPreview> previews;

  FullImageViewer viewerAt(int index) => FullImageViewer(
    items: [for (final preview in previews) preview.image],
    videos: [for (final preview in previews) preview.video],
    startIndex: index,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = profileStoryGridColumnCount(constraints.maxWidth);
      final width = (constraints.maxWidth - (columns - 1)) / columns;
      return GridView.builder(
        primary: true,
        padding: const EdgeInsets.only(bottom: 32),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 1,
          mainAxisSpacing: 1,
          childAspectRatio: 0.73,
        ),
        itemCount: previews.length,
        itemBuilder: (context, index) => _ProfileStoryTile(
          story: previews[index].tile,
          logicalWidth: width,
          onTap: () => showAdaptiveMediaRoute<void>(
            context: context,
            builder: (_) => viewerAt(index),
          ),
        ),
      );
    },
  );
}

class _ProfileStoryTile extends StatelessWidget {
  const _ProfileStoryTile({
    super.key,
    required this.story,
    required this.logicalWidth,
    required this.onTap,
  });

  final ProfileStoryTileModel story;
  final double logicalWidth;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final duration = story.isVideo && story.durationSeconds > 0
        ? profileStoryDurationLabel(story.durationSeconds)
        : null;
    final views = story.viewCount == null
        ? null
        : profileStoryCompactCount(story.viewCount!);
    final mediaLabel = AppStrings.t(
      story.isVideo
          ? AppStringKeys.sharedMediaVideos
          : AppStringKeys.sharedMediaPhotos,
    );
    final semanticParts = <String?>[
      mediaLabel,
      duration,
      if (views != null)
        '${AppStrings.t(AppStringKeys.resourceMetricsViews)} $views',
      if (story.caption.isNotEmpty) story.caption,
    ].whereType<String>();
    final cacheWidth = (logicalWidth * MediaQuery.devicePixelRatioOf(context))
        .ceil();
    return Semantics(
      button: onTap != null,
      label: semanticParts.join(', '),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: context.colors.groupedBackground,
            child: story.image == null
                ? Center(
                    child: Icon(
                      story.isVideo ? Icons.videocam_outlined : NavoGlyph.image,
                      color: context.colors.textSecondary,
                      size: 30,
                    ),
                  )
                : TDImage(
                    photo: story.image,
                    cornerRadius: 0,
                    cacheWidth: cacheWidth,
                  ),
          ),
          if (views != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 54,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.62),
                    ],
                  ),
                ),
              ),
            ),
          if (duration != null)
            Positioned(
              left: 9,
              top: 9,
              child: _ProfileStoryOverlayPill(text: duration),
            ),
          if (views != null)
            Positioned(
              left: 10,
              bottom: 8,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AppIcon(
                    HeroAppIcons.eye,
                    size: 17,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    views,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: AppTextSize.callout,
                      fontWeight: FontWeight.w500,
                      height: 1,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 3)],
                    ),
                  ),
                ],
              ),
            ),
          Positioned.fill(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                overlayColor: WidgetStatePropertyAll(
                  Colors.white.withValues(alpha: 0.09),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileStoryOverlayPill extends StatelessWidget {
  const _ProfileStoryOverlayPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.68),
      borderRadius: BorderRadius.circular(AppRadius.control),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: AppTextSize.footnote,
          fontWeight: FontWeight.w500,
          height: 1,
        ),
      ),
    ),
  );
}
