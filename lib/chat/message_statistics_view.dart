//
//  message_statistics_view.dart
//
//  Per-message statistics (views/shares and reactions graphs) for channel
//  posts, aligned with the official client's post statistics.
//

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/l10n/app_localizations.dart';

import 'package:navo/theme/glass_surface_style.dart';
import '../components/statistics_chart.dart';
import '../components/navo_glass_components.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';

class MessageStatisticsView extends StatefulWidget {
  const MessageStatisticsView({
    super.key,
    required this.chatId,
    required this.title,
    this.messageId = 0,
    this.storyId = 0,
    this.isStory = false,
    this.views = 0,
    this.forwards = 0,
    this.reactions = 0,
  });

  final int chatId;
  final String title;
  final int messageId;
  final int storyId;
  final bool isStory;
  final int views;
  final int forwards;
  final int reactions;

  @override
  State<MessageStatisticsView> createState() => _MessageStatisticsViewState();
}

class _MessageStatisticsViewState extends State<MessageStatisticsView> {
  final TdClient _client = TdClient.shared;

  StatsGraphData? _interactionGraph;
  StatsGraphData? _reactionGraph;
  bool _loading = true;
  bool _failed = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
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
      final stats = widget.isStory
          ? await _client.query({
              '@type': 'getStoryStatistics',
              'chat_id': widget.chatId,
              'story_id': widget.storyId,
              'is_dark': isDark,
            })
          : await _client.query({
              '@type': 'getMessageStatistics',
              'chat_id': widget.chatId,
              'message_id': widget.messageId,
              'is_dark': isDark,
            });
      final interaction = await _resolveGraph(
        stats.obj(
          widget.isStory
              ? 'story_interaction_graph'
              : 'message_interaction_graph',
        ),
      );
      final reaction = await _resolveGraph(
        stats.obj(
          widget.isStory ? 'story_reaction_graph' : 'message_reaction_graph',
        ),
      );
      if (mounted) {
        _interactionGraph = interaction;
        _reactionGraph = reaction;
      }
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<StatsGraphData?> _resolveGraph(Map<String, dynamic>? graph) async {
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
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(
                widget.isStory
                    ? AppStringKeys.channelStatsStoryStats
                    : AppStringKeys.channelStatsMessageStats,
              ),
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
    final c = context.colors;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            widget.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.callout(c.textSecondary),
          ),
        ),
        if (widget.views > 0 ||
            widget.forwards > 0 ||
            widget.reactions > 0) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _overviewCard(
                  AppStrings.t(AppStringKeys.channelStatsViews),
                  formatCompactCount(widget.views),
                  c,
                ),
                _overviewCard(
                  AppStrings.t(AppStringKeys.channelStatsShares),
                  formatCompactCount(widget.forwards),
                  c,
                ),
                _overviewCard(
                  AppStrings.t(AppStringKeys.channelStatsReactions),
                  formatCompactCount(widget.reactions),
                  c,
                ),
              ],
            ),
          ),
        ],
        if (_interactionGraph != null)
          _graphSection(
            AppStrings.t(
              widget.isStory
                  ? AppStringKeys.channelStatsStoryInteractions
                  : AppStringKeys.channelStatsMessageInteractions,
            ),
            _interactionGraph!,
          ),
        if (_reactionGraph != null) ...[
          const SizedBox(height: 22),
          _graphSection(
            AppStrings.t(
              widget.isStory
                  ? AppStringKeys.channelStatsStoryReactions
                  : AppStringKeys.channelStatsMessageReactions,
            ),
            _reactionGraph!,
          ),
        ],
        if (_interactionGraph == null && _reactionGraph == null)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Center(
              child: Text(
                AppStrings.t(AppStringKeys.channelStatsEmpty),
                style: AppTextStyle.footnote(c.textSecondary),
              ),
            ),
          ),
      ],
    );
  }

  Widget _overviewCard(String label, String value, AppColors c) {
    return glassSurface(
      semantic: GlassSemantic.card,
      enableBlur: false,
      width: 150,
      borderRadius: BorderRadius.circular(AppRadius.control),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: AppTextStyle.display(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ).copyWith(fontSize: AppTextSize.sectionTitle),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption(c.textSecondary),
          ),
        ],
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

  Widget _graphSection(String title, StatsGraphData data) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Text(title, style: AppTextStyle.footnote(c.textTertiary)),
        ),
        SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
              child: StatisticsChart(data: data, zoomLoader: _zoomGraph),
            ),
          ],
        ),
      ],
    );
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
}
