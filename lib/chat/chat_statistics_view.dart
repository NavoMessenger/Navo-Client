//
//  chat_statistics_view.dart
//
//  Channel / supergroup statistics (aligned with the official client):
//  overview cards, statistical graphs, channel recent posts with per-message
//  statistics, and group top senders / admins / inviters.
//

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../boost/chat_boost_view.dart';
import '../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/statistics_chart.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'message_statistics_view.dart';
import 'package:navo/app/navo_router.dart';

class ChatStatisticsView extends StatefulWidget {
  const ChatStatisticsView({
    super.key,
    required this.chatId,
    required this.title,
    required this.isChannel,
  });

  final int chatId;
  final String title;
  final bool isChannel;

  @override
  State<ChatStatisticsView> createState() => _ChatStatisticsViewState();
}

class _OverviewCardData {
  const _OverviewCardData({
    required this.label,
    required this.valueText,
    this.growthText,
    this.growthColor,
  });

  final String label;
  final String valueText;
  final String? growthText;
  final Color? growthColor;
}

class _RecentPost {
  const _RecentPost({
    required this.messageId,
    required this.storyId,
    required this.summary,
    required this.date,
    required this.views,
    required this.forwards,
    required this.reactions,
  });

  final int messageId;
  final int storyId;
  final String summary;
  final int date;
  final int views;
  final int forwards;
  final int reactions;
}

class _TopUser {
  const _TopUser({
    required this.userId,
    required this.name,
    required this.metric,
    this.photo,
  });

  final int userId;
  final String name;
  final String metric;
  final TdFileRef? photo;
}

class _ChatStatisticsViewState extends State<ChatStatisticsView> {
  final TdClient _client = TdClient.shared;

  static const _channelGraphFields = [
    'member_count_graph',
    'join_graph',
    'mute_graph',
    'view_count_by_hour_graph',
    'view_count_by_source_graph',
    'join_by_source_graph',
    'language_graph',
    'message_interaction_graph',
    'instant_view_interaction_graph',
    'message_reaction_graph',
    'story_interaction_graph',
    'story_reaction_graph',
  ];

  static const _groupGraphFields = [
    'member_count_graph',
    'join_graph',
    'join_by_source_graph',
    'language_graph',
    'message_content_graph',
    'action_graph',
    'day_graph',
    'week_graph',
  ];

  Map<String, dynamic>? _stats;
  final Map<String, StatsGraphData?> _graphs = {};
  final Map<String, String> _graphErrors = {};
  List<_RecentPost> _recentPosts = const [];
  List<_TopUser> _topSenders = const [];
  List<_TopUser> _topAdmins = const [];
  List<_TopUser> _topInviters = const [];
  bool _loading = true;
  bool _failed = false;
  bool _initialized = false;
  late final int _owner;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    _owner = _client.requestClientId;
    // Theme.of is only safe after initState; kick off the first load here.
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      final stats = await _client.query({
        '@type': 'getChatStatistics',
        'chat_id': widget.chatId,
        'is_dark': isDark,
      });
      _stats = stats;
      _graphs.clear();
      _graphErrors.clear();
      final fields = widget.isChannel ? _channelGraphFields : _groupGraphFields;
      for (final field in fields) {
        final graph = await _resolveGraph(field, stats.obj(field));
        if (mounted) _graphs[field] = graph;
      }
      if (widget.isChannel) {
        await _loadRecentPosts(stats);
      } else {
        await _loadTopUsers(stats);
      }
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<StatsGraphData?> _resolveGraph(
    String field,
    Map<String, dynamic>? graph,
  ) async {
    if (graph == null) return null;
    switch (graph.type) {
      case 'statisticalGraphData':
        return StatsGraphData.tryParse(graph.str('json_data') ?? '');
      case 'statisticalGraphAsync':
        final token = graph.str('token') ?? '';
        if (token.isEmpty) return null;
        try {
          final res = await _client.query({
            '@type': 'getStatisticalGraph',
            'chat_id': widget.chatId,
            'token': token,
            'x': 0,
          });
          if (res.type == 'statisticalGraphData') {
            return StatsGraphData.tryParse(res.str('json_data') ?? '');
          }
        } catch (_) {}
        return null;
      case 'statisticalGraphError':
        final message = graph.str('error_message') ?? '';
        if (mounted && message.isNotEmpty) _graphErrors[field] = message;
        return null;
      default:
        return null;
    }
  }

  Future<void> _loadRecentPosts(Map<String, dynamic> stats) async {
    final entries = stats.objects('recent_interactions') ?? const [];
    final posts = <_RecentPost>[];
    var loaded = 0;
    for (final entry in entries) {
      if (loaded >= 20) break;
      final objectType = entry.obj('object_type');
      final isStory = objectType?.type == 'chatStatisticsObjectTypeStory';
      final isMessage = objectType?.type == 'chatStatisticsObjectTypeMessage';
      if (!isMessage && !isStory) continue;
      final messageId = isMessage ? objectType?.int64('message_id') ?? 0 : 0;
      final storyId = isStory ? objectType?.integer('story_id') ?? 0 : 0;
      if (messageId == 0 && storyId == 0) continue;
      loaded++;
      var summary = '';
      var date = 0;
      if (isMessage) {
        try {
          final msg = await _client.query({
            '@type': 'getMessage',
            'chat_id': widget.chatId,
            'message_id': messageId,
          });
          summary = TDParse.messageText(msg.obj('content') ?? const {});
          date = msg.integer('date') ?? 0;
        } catch (_) {}
      } else {
        summary = AppStrings.t(AppStringKeys.channelStatsStory);
        try {
          final story = await _client.query({
            '@type': 'getStory',
            'story_poster_chat_id': widget.chatId,
            'story_id': storyId,
            'only_local': false,
          });
          date = story.integer('date') ?? 0;
          final caption = story.obj('caption')?.str('text') ?? '';
          if (caption.isNotEmpty) summary = caption;
        } catch (_) {}
      }
      posts.add(
        _RecentPost(
          messageId: messageId,
          storyId: storyId,
          summary: summary.isEmpty
              ? AppStrings.t(
                  isStory
                      ? AppStringKeys.channelStatsStoryStats
                      : AppStringKeys.channelStatsMessageStats,
                )
              : summary,
          date: date,
          views: entry.integer('view_count') ?? 0,
          forwards: entry.integer('forward_count') ?? 0,
          reactions: entry.integer('reaction_count') ?? 0,
        ),
      );
    }
    if (mounted) _recentPosts = posts;
  }

  Future<void> _loadTopUsers(Map<String, dynamic> stats) async {
    final senders = await _resolveTopUsers(stats.objects('top_senders'), (
      entry,
    ) {
      final messages = entry.integer('sent_message_count') ?? 0;
      final characters = entry.integer('average_character_count') ?? 0;
      return [
        AppStrings.t(AppStringKeys.channelStatsMessagesSent, {
          'value1': formatCompactCount(messages),
        }),
        if (characters > 0)
          AppStrings.t(AppStringKeys.channelStatsCharactersPerMessage, {
            'value1': formatCompactCount(characters),
          }),
      ].join(' · ');
    });
    final admins = await _resolveTopUsers(stats.objects('top_administrators'), (
      entry,
    ) {
      final deletions = entry.integer('deleted_message_count') ?? 0;
      final bans = entry.integer('banned_user_count') ?? 0;
      final restrictions = entry.integer('restricted_user_count') ?? 0;
      return [
        if (deletions > 0)
          AppStrings.t(AppStringKeys.channelStatsDeletions, {
            'value1': formatCompactCount(deletions),
          }),
        if (bans > 0)
          AppStrings.t(AppStringKeys.channelStatsBans, {
            'value1': formatCompactCount(bans),
          }),
        if (restrictions > 0)
          AppStrings.t(AppStringKeys.channelStatsRestrictions, {
            'value1': formatCompactCount(restrictions),
          }),
      ].join(' · ');
    });
    final inviters = await _resolveTopUsers(
      stats.objects('top_inviters'),
      (entry) => AppStrings.t(AppStringKeys.channelStatsInvitations, {
        'value1': formatCompactCount(entry.integer('added_member_count') ?? 0),
      }),
    );
    if (mounted) {
      _topSenders = senders;
      _topAdmins = admins;
      _topInviters = inviters;
    }
  }

  Future<List<_TopUser>> _resolveTopUsers(
    List<Map<String, dynamic>>? entries,
    String Function(Map<String, dynamic>) metricOf,
  ) async {
    if (entries == null || entries.isEmpty) return const [];
    final result = <_TopUser>[];
    for (final entry in entries) {
      final userId = entry.int64('user_id') ?? 0;
      if (userId == 0) continue;
      var name = 'User $userId';
      TdFileRef? photo;
      try {
        final user = await _client.query({
          '@type': 'getUser',
          'user_id': userId,
        });
        final first = user.str('first_name') ?? '';
        final last = user.str('last_name') ?? '';
        name = [first, last].where((s) => s.isNotEmpty).join(' ');
        if (name.isEmpty) name = user.str('username') ?? name;
        photo = TDParse.smallPhoto(user.obj('profile_photo'));
      } catch (_) {}
      result.add(
        _TopUser(
          userId: userId,
          name: name,
          metric: metricOf(entry),
          photo: photo,
        ),
      );
    }
    return result;
  }

  List<_OverviewCardData> _overviewCards(Map<String, dynamic> stats) {
    final fields = widget.isChannel
        ? const [
            ('member_count', AppStringKeys.channelStatsFollowers),
            (
              'enabled_notifications_percentage',
              AppStringKeys.channelStatsEnabledNotifications,
            ),
            ('mean_message_view_count', AppStringKeys.channelStatsMeanViews),
            ('mean_story_view_count', AppStringKeys.channelStatsViewsPerStory),
          ]
        : const [
            ('member_count', AppStringKeys.channelStatsMembers),
            ('message_count', AppStringKeys.channelStatsMessages),
            ('viewer_count', AppStringKeys.channelStatsViewingMembers),
            ('sender_count', AppStringKeys.channelStatsPostingMembers),
          ];
    return [
      for (final (key, label) in fields)
        _OverviewCardData(
          label: AppStrings.t(label),
          valueText: _overviewValueText(stats.obj(key), key),
          growthText: _overviewGrowthText(stats.obj(key)),
          growthColor: _overviewGrowthColor(stats.obj(key)),
        ),
    ];
  }

  String _overviewValueText(Map<String, dynamic>? value, String key) {
    if (key == 'enabled_notifications_percentage') {
      final percent = value?.dbl('value') ?? 0;
      return percent == percent.roundToDouble()
          ? '${percent.round()}%'
          : '${percent.toStringAsFixed(1)}%';
    }
    return formatCompactCount(value?.dbl('value') ?? 0);
  }

  String? _overviewGrowthText(Map<String, dynamic>? value) {
    if (value == null) return null;
    final current = value.dbl('value') ?? 0;
    final previous = value.dbl('previous_value') ?? 0;
    final diff = current - previous;
    if (diff == 0 || previous == 0) return null;
    final percent = value.dbl('growth_rate_percentage') ?? 0;
    final diffAbs = diff.abs();
    final diffText = diffAbs >= 1000000
        ? formatCompactCount(diffAbs)
        : diffAbs.round().toString();
    final percentText = percent == percent.roundToDouble()
        ? percent.round().toString()
        : percent.toStringAsFixed(1);
    return '${diff > 0 ? '+' : '−'}$diffText ($percentText%)';
  }

  Color? _overviewGrowthColor(Map<String, dynamic>? value) {
    if (value == null) return null;
    final current = value.dbl('value') ?? 0;
    final previous = value.dbl('previous_value') ?? 0;
    final diff = current - previous;
    if (diff == 0 || previous == 0) return null;
    return diff > 0 ? context.colors.success : context.colors.danger;
  }

  String _graphTitle(String field) => switch (field) {
    'member_count_graph' => AppStrings.t(
      AppStringKeys.channelStatsMemberGrowth,
    ),
    'join_graph' =>
      widget.isChannel
          ? AppStrings.t(AppStringKeys.channelStatsFollowers)
          : AppStrings.t(AppStringKeys.channelStatsGroupMembers),
    'mute_graph' => AppStrings.t(AppStringKeys.channelStatsNotifications),
    'view_count_by_hour_graph' => AppStrings.t(
      AppStringKeys.channelStatsViewsByHour,
    ),
    'view_count_by_source_graph' => AppStrings.t(
      AppStringKeys.channelStatsViewsBySource,
    ),
    'join_by_source_graph' => AppStrings.t(
      AppStringKeys.channelStatsJoinBySource,
    ),
    'language_graph' =>
      widget.isChannel
          ? AppStrings.t(AppStringKeys.channelStatsLanguages)
          : AppStrings.t(AppStringKeys.channelStatsGroupLanguage),
    'message_interaction_graph' => AppStrings.t(
      AppStringKeys.channelStatsMessageInteractions,
    ),
    'instant_view_interaction_graph' => AppStrings.t(
      AppStringKeys.channelStatsIVInteractions,
    ),
    'message_reaction_graph' => AppStrings.t(
      AppStringKeys.channelStatsMessageReactions,
    ),
    'story_interaction_graph' => AppStrings.t(
      AppStringKeys.channelStatsStoryInteractions,
    ),
    'story_reaction_graph' => AppStrings.t(
      AppStringKeys.channelStatsStoryReactions,
    ),
    'message_content_graph' => AppStrings.t(
      AppStringKeys.channelStatsMessageContent,
    ),
    'action_graph' => AppStrings.t(AppStringKeys.channelStatsActions),
    'day_graph' => AppStrings.t(AppStringKeys.channelStatsActivityDay),
    'week_graph' => AppStrings.t(AppStringKeys.channelStatsTopDaysOfWeek),
    _ => field,
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.channelStatsTitle),
              onBack: () => Navigator.of(context).pop(),
              trailingIcon: NavoGlyph.arrowsRotate,
              onTrailing: _loading ? null : _load,
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return _loadingView();
    if (_failed) return _errorView();
    final stats = _stats;
    if (stats == null) return _errorView();
    final overview = _overviewCards(stats);
    final fields = widget.isChannel ? _channelGraphFields : _groupGraphFields;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
      children: [
        _overviewSection(stats, overview),
        ListTile(
          leading: const Icon(Icons.bolt_rounded),
          title: Text(
            AppStrings.t(
              widget.isChannel
                  ? AppStringKeys.boostTitle
                  : AppStringKeys.boostGroupTitle,
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            if (_client.isClientActiveForSlot(_client.activeSlot, _owner)) {
              ChatBoostView.show(
                context,
                chatId: widget.chatId,
                title: widget.title,
              );
            }
          },
        ),
        for (final field in fields) ...[
          const SizedBox(height: 22),
          _graphSection(field),
        ],
        if (widget.isChannel) ...[
          const SizedBox(height: 22),
          _recentPostsSection(),
        ] else ...[
          if (_topSenders.isNotEmpty) ...[
            const SizedBox(height: 22),
            _topSection(
              AppStrings.t(AppStringKeys.channelStatsTopSenders),
              _topSenders,
            ),
          ],
          if (_topAdmins.isNotEmpty) ...[
            const SizedBox(height: 22),
            _topSection(
              AppStrings.t(AppStringKeys.channelStatsTopAdmins),
              _topAdmins,
            ),
          ],
          if (_topInviters.isNotEmpty) ...[
            const SizedBox(height: 22),
            _topSection(
              AppStrings.t(AppStringKeys.channelStatsTopInviters),
              _topInviters,
            ),
          ],
        ],
      ],
    );
  }

  Widget _overviewSection(
    Map<String, dynamic> stats,
    List<_OverviewCardData> overview,
  ) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.t(AppStringKeys.channelStatsOverview),
                style: AppTextStyle.footnote(c.textTertiary),
              ),
              _periodSubtitle(stats, c),
            ],
          ),
        ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [for (final card in overview) _OverviewCard(data: card)],
        ),
      ],
    );
  }

  Widget _periodSubtitle(Map<String, dynamic> stats, AppColors c) {
    final period = stats.obj('period');
    if (period == null) return const SizedBox.shrink();
    final start = period.integer('start_date') ?? 0;
    final end = period.integer('end_date') ?? 0;
    if (start == 0 || end == 0) return const SizedBox.shrink();
    final format = DateFormat('MMM d, yyyy');
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Text(
        '${format.format(DateTime.fromMillisecondsSinceEpoch(start * 1000))}'
        ' — '
        '${format.format(DateTime.fromMillisecondsSinceEpoch(end * 1000))}',
        style: AppTextStyle.tiny(c.textTertiary),
      ),
    );
  }

  Widget _errorView() {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            AppStrings.t(AppStringKeys.channelStatsLoadFailed),
            style: AppTextStyle.callout(c.textSecondary),
          ),
          const SizedBox(height: 14),
          NavoGlassButton(
            prominent: true,
            onPressed: _load,
            child: Text(AppStrings.t(AppStringKeys.resourceCatalogRetry)),
          ),
        ],
      ),
    );
  }

  Widget _loadingView() {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CupertinoActivityIndicator(),
          const SizedBox(height: 12),
          Text(
            AppStrings.t(AppStringKeys.channelStatsLoading),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _graphSection(String field) {
    final data = _graphs[field];
    final error = _graphErrors[field];
    if (error != null) {
      return _section(_graphTitle(field), [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Text(
            error,
            style: AppTextStyle.caption(context.colors.textSecondary),
          ),
        ),
      ]);
    }
    if (data == null || data.isEmpty) return const SizedBox.shrink();
    return _section(_graphTitle(field), [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
        child: StatisticsChart(data: data, zoomLoader: _zoomGraph),
      ),
    ]);
  }

  Future<StatsGraphData?> _zoomGraph(String token, int x) async {
    try {
      final res = await _client.query({
        '@type': 'getStatisticalGraph',
        'chat_id': widget.chatId,
        'token': token,
        'x': x,
      });
      if (res.type == 'statisticalGraphData') {
        return StatsGraphData.tryParse(res.str('json_data') ?? '');
      }
    } catch (_) {}
    return null;
  }

  Widget _recentPostsSection() {
    if (_recentPosts.isEmpty) {
      return _section(AppStrings.t(AppStringKeys.channelStatsRecentPosts), [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Text(
            AppStrings.t(AppStringKeys.channelStatsEmpty),
            style: AppTextStyle.footnote(context.colors.textSecondary),
          ),
        ),
      ]);
    }
    final c = context.colors;
    return _section(AppStrings.t(AppStringKeys.channelStatsRecentPosts), [
      for (var i = 0; i < _recentPosts.length; i++) ...[
        if (i > 0) const InsetDivider(leadingInset: 14),
        _recentPostRow(_recentPosts[i], c),
      ],
    ]);
  }

  Widget _recentPostRow(_RecentPost post, AppColors c) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => NavoRouter.pushPage<void>(
        context,
        post.storyId != 0
            ? MessageStatisticsView(
                chatId: widget.chatId,
                storyId: post.storyId,
                title: post.summary,
                isStory: true,
              )
            : MessageStatisticsView(
                chatId: widget.chatId,
                messageId: post.messageId,
                title: post.summary,
              ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    post.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.callout(c.textPrimary),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _postSubtitle(post),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption(c.textTertiary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            AppIcon(
              HeroAppIcons.next(context),
              size: 14,
              color: c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  String _postSubtitle(_RecentPost post) {
    final date = post.date == 0
        ? ''
        : DateFormat(
            'MMM d',
          ).format(DateTime.fromMillisecondsSinceEpoch(post.date * 1000));
    final metrics = [
      '${AppStrings.t(AppStringKeys.channelStatsViews)} ${formatCompactCount(post.views)}',
      '${AppStrings.t(AppStringKeys.channelStatsShares)} ${formatCompactCount(post.forwards)}',
      '${AppStrings.t(AppStringKeys.channelStatsReactions)} ${formatCompactCount(post.reactions)}',
    ];
    return [if (date.isNotEmpty) date, ...metrics].join(' · ');
  }

  Widget _topSection(String title, List<_TopUser> users) {
    final c = context.colors;
    return _section(title, [
      for (var i = 0; i < users.length; i++) ...[
        if (i > 0) const InsetDivider(leadingInset: 58),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              PhotoAvatar(
                title: users[i].name,
                photo: users[i].photo,
                size: 34,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  users[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.callout(c.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                users[i].metric,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption(c.textTertiary),
              ),
            ],
          ),
        ),
      ],
    ]);
  }

  Widget _section(String title, List<Widget> children) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Text(title, style: AppTextStyle.footnote(c.textTertiary)),
        ),
        SettingsCard(children: children),
      ],
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.data});

  final _OverviewCardData data;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return glassSurface(
      semantic: GlassSemantic.card,
      enableBlur: false,
      width: 160,
      borderRadius: BorderRadius.circular(12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            data.valueText,
            style: AppTextStyle.display(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ).copyWith(fontSize: 20),
          ),
          const SizedBox(height: 3),
          Text(
            data.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption(c.textSecondary),
          ),
          if (data.growthText != null) ...[
            const SizedBox(height: 4),
            Text(
              data.growthText!,
              style: AppTextStyle.tiny(data.growthColor ?? c.textTertiary),
            ),
          ],
        ],
      ),
    );
  }
}
