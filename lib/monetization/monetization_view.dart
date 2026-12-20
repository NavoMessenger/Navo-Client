//
//  monetization_view.dart
//
//  Channel / bot earnings screen (aligned with the official Android
//  ChannelMonetizationLayout / BotStarsActivity): TON balance card
//  (channels), Stars balance card, revenue graphs, transaction history,
//  Fragment withdrawal and the Telegram Ads purchase entry.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:navo/theme/glass_surface_style.dart';
import '../components/navo_feedback.dart';
import '../components/statistics_chart.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/auto_pagination_trigger.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'monetization_models.dart';
import 'monetization_store.dart';
import 'withdraw_sheet.dart';

class MonetizationView extends StatefulWidget {
  const MonetizationView({
    super.key,
    this.chatId,
    this.userId,
    required this.title,
    this.isChannel = false,
  });

  /// Channel owner (chat id) — shows the sponsored-message TON card too.
  final int? chatId;

  /// Bot owner (user id).
  final int? userId;
  final String title;
  final bool isChannel;

  @override
  State<MonetizationView> createState() => _MonetizationViewState();
}

class _MonetizationViewState extends State<MonetizationView> {
  final TdClient _client = TdClient.shared;
  bool _initialized = false;
  bool _loading = true;
  bool _failed = false;

  StarRevenueStatus? _starStatus;
  ChatRevenueAmount? _chatAmount;
  double _starUsdRate = 0;
  double _chatUsdRate = 0;
  StatsGraphData? _impressionsGraph;
  StatsGraphData? _starGraph;
  StatsGraphData? _chatGraph;

  final List<MonetizationTransaction> _transactions = [];
  String _inOffset = '';
  String _outOffset = '';
  bool _inHasMore = true;
  bool _outHasMore = true;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;
  int _txTab = 0; // 0 = all, 1 = incoming, 2 = outgoing
  final Map<int, String> _counterpartNames = {};

  int get _ownerId => widget.chatId ?? widget.userId ?? 0;

  Map<String, dynamic> get _owner => widget.chatId != null
      ? {'@type': 'messageSenderChat', 'chat_id': widget.chatId}
      : {'@type': 'messageSenderUser', 'user_id': widget.userId};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      final starRes = await _client.query({
        '@type': 'getStarRevenueStatistics',
        'owner_id': _owner,
        'is_dark': isDark,
      });
      final starStatus = StarRevenueStatus.fromJson(starRes.obj('status'));
      final starGraph = await _resolveGraph(
        starRes.obj('revenue_by_day_graph'),
      );
      if (!mounted) return;

      ChatRevenueAmount? chatAmount;
      StatsGraphData? impressionsGraph;
      StatsGraphData? chatGraph;
      var chatUsdRate = 0.0;
      if (widget.isChannel && widget.chatId != null) {
        try {
          final chatRes = await _client.query({
            '@type': 'getChatRevenueStatistics',
            'chat_id': widget.chatId,
            'is_dark': isDark,
          });
          chatAmount = ChatRevenueAmount.fromJson(
            chatRes.obj('revenue_amount'),
          );
          chatUsdRate = chatRes.dbl('usd_rate') ?? 0;
          // revenue_by_hour_graph 即官方 top_hours_graph（广告展示次数）。
          impressionsGraph = await _resolveGraph(
            chatRes.obj('revenue_by_hour_graph'),
          );
          chatGraph = await _resolveGraph(chatRes.obj('revenue_graph'));
          if (!mounted) return;
        } catch (_) {
          // Stars-only permission: TON sponsored revenue stays hidden.
        }
      }

      await _loadTransactions(reset: true);
      if (!mounted) return;
      setState(() {
        _starStatus = starStatus;
        _starUsdRate = starRes.dbl('usd_rate') ?? 0;
        _starGraph = starGraph;
        _impressionsGraph = impressionsGraph;
        _chatAmount = chatAmount;
        _chatUsdRate = chatUsdRate;
        _chatGraph = chatGraph;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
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
            'chat_id': _ownerId,
            'token': token,
            'x': 0,
          });
          if (res.type == 'statisticalGraphData') {
            return StatsGraphData.tryParse(res.str('json_data') ?? '');
          }
        } catch (_) {}
        return null;
      case 'statisticalGraphError':
        return null;
      default:
        return null;
    }
  }

  Future<void> _loadTransactions({bool reset = false}) async {
    if (reset) {
      _transactions.clear();
      _inOffset = '';
      _outOffset = '';
      _inHasMore = true;
      _outHasMore = true;
    }
    final incoming = await _fetchStarTx(
      'transactionDirectionIncoming',
      _inOffset,
    );
    final outgoing = await _fetchStarTx(
      'transactionDirectionOutgoing',
      _outOffset,
    );
    _transactions
      ..addAll(incoming.items)
      ..addAll(outgoing.items);
    _inOffset = incoming.nextOffset;
    _outOffset = outgoing.nextOffset;
    _inHasMore = incoming.nextOffset.isNotEmpty;
    _outHasMore = outgoing.nextOffset.isNotEmpty;
    _sortTransactions();
  }

  Future<void> _loadMoreTransactions() async {
    if (_loadingMore) return;
    if (!_inHasMore && !_outHasMore) return;
    _loadingMore = true;
    _loadMoreFailed = false;
    if (mounted) setState(() {});
    try {
      if (_inHasMore) {
        final page = await _fetchStarTx(
          'transactionDirectionIncoming',
          _inOffset,
        );
        if (!page.success) throw StateError('incoming transactions failed');
        _transactions.addAll(page.items);
        _inHasMore = page.nextOffset.isNotEmpty && page.nextOffset != _inOffset;
        _inOffset = page.nextOffset;
      }
      if (_outHasMore) {
        final page = await _fetchStarTx(
          'transactionDirectionOutgoing',
          _outOffset,
        );
        if (!page.success) throw StateError('outgoing transactions failed');
        _transactions.addAll(page.items);
        _outHasMore =
            page.nextOffset.isNotEmpty && page.nextOffset != _outOffset;
        _outOffset = page.nextOffset;
      }
      _sortTransactions();
    } catch (_) {
      _loadMoreFailed = true;
    }
    _loadingMore = false;
    if (mounted) setState(() {});
  }

  void _sortTransactions() {
    _transactions.sort((a, b) => b.date.compareTo(a.date));
  }

  Future<
    ({List<MonetizationTransaction> items, String nextOffset, bool success})
  >
  _fetchStarTx(String direction, String offset) async {
    try {
      final res = await _client.query({
        '@type': 'getStarTransactions',
        'owner_id': _owner,
        'subscription_id': '',
        'direction': {'@type': direction},
        'offset': offset,
        'limit': 25,
      });
      final items = <MonetizationTransaction>[];
      for (final t
          in res.objects('transactions') ?? const <Map<String, dynamic>>[]) {
        final tx = parseStarTransaction(t);
        if (tx != null) items.add(tx);
      }
      return (
        items: items,
        nextOffset: res.str('next_offset') ?? '',
        success: true,
      );
    } catch (_) {
      return (
        items: const <MonetizationTransaction>[],
        nextOffset: '',
        success: false,
      );
    }
  }

  // MARK: - Withdraw / ads actions

  Future<void> _withdrawStars() async {
    final status = _starStatus;
    if (status == null) return;
    final result = await showWithdrawSheet(
      context: context,
      title: AppStrings.t(AppStringKeys.monetizationWithdrawViaFragment),
      available: status.available,
      allowAmount: true,
    );
    if (result == null || !mounted) return;
    try {
      final res = await _client.query(
        MonetizationApi.starWithdrawalRequest(
          owner: _owner,
          starCount: result.amount,
          password: result.password,
        ),
      );
      final url = MonetizationApi.urlFromResponse(res);
      if (url != null) {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      }
    } on TdError catch (e) {
      if (!mounted) return;
      _handleWithdrawError(e);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.monetizationWithdrawFailed);
    }
  }

  Future<void> _withdrawTon() async {
    final amount = _chatAmount;
    if (amount == null || widget.chatId == null) return;
    final result = await showWithdrawSheet(
      context: context,
      title: AppStrings.t(AppStringKeys.monetizationWithdrawViaFragment),
      available: 0,
      allowAmount: false,
    );
    if (result == null || !mounted) return;
    try {
      final res = await _client.query(
        MonetizationApi.chatRevenueWithdrawalRequest(
          chatId: widget.chatId!,
          password: result.password,
        ),
      );
      final url = MonetizationApi.urlFromResponse(res);
      if (url != null) {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      }
    } on TdError catch (e) {
      if (!mounted) return;
      _handleWithdrawError(e);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.monetizationWithdrawFailed);
    }
  }

  void _handleWithdrawError(TdError e) {
    final message = e.message;
    if (message.contains('PASSWORD_MISSING')) {
      showToast(context, AppStringKeys.monetizationWithdrawNeedTwoStep);
    } else if (message.contains('PASSWORD_TOO_FRESH') ||
        message.contains('SESSION_TOO_FRESH')) {
      showToast(context, AppStringKeys.monetizationWithdrawTooFresh);
    } else if (message.contains('PASSWORD')) {
      showToast(context, AppStringKeys.authInvalidPassword);
    } else {
      showToast(context, AppStringKeys.monetizationWithdrawFailed);
    }
  }

  Future<void> _openAds() async {
    try {
      final res = await _client.query({
        '@type': 'getStarAdAccountUrl',
        'owner_id': _owner,
      });
      final url = res.str('url');
      if (url != null && url.isNotEmpty) {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      } else {
        if (!mounted) return;
        showToast(context, AppStringKeys.monetizationOpenAdsFailed);
      }
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.monetizationOpenAdsFailed);
    }
  }

  void _onTxTap(MonetizationTransaction tx) {
    final url = tx.url;
    if (url == null || url.isEmpty) return;
    unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));
  }

  // MARK: - UI

  @override
  Widget build(BuildContext context) {
    final store = context.watch<MonetizationStore>();
    final starStatus = store.starStatusFor(_ownerId) ?? _starStatus;
    final chatAmount = widget.isChannel
        ? (store.chatAmountFor(_ownerId) ?? _chatAmount)
        : null;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.monetizationTitle),
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: _body(starStatus: starStatus, chatAmount: chatAmount),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body({
    required StarRevenueStatus? starStatus,
    required ChatRevenueAmount? chatAmount,
  }) {
    if (_loading) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.monetizationLoadFailed),
              style: AppTextStyle.body(context.colors.textSecondary),
            ),
            const SizedBox(height: 12),
            NavoGlassButton(
              prominent: true,
              onPressed: () => unawaited(_load()),
              child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xxl,
        14,
        AppSpacing.xxl,
        24,
      ),
      children: [
        _overviewCard(starStatus: starStatus, chatAmount: chatAmount),
        if (chatAmount != null) _tonCard(chatAmount),
        if (starStatus != null) _starsCard(starStatus),
        if (_impressionsGraph != null)
          _chartCard(
            title: AppStrings.t(AppStringKeys.monetizationImpressions),
            data: _impressionsSlice(),
            // 小时索引 x 会把两端日期渲染成 1月1：保留拖拽选择器但隐藏日期文本。
            showTimelineLabels: false,
          ),
        if (_chatGraph != null)
          _chartCard(
            title: AppStrings.t(AppStringKeys.monetizationAdRevenue),
            // revenue_graph 为 nanoton，缩放到 TON 显示。
            data: _chatGraph?.scaled(1e-9),
            valueFormatter: _tonChartValue,
          ),
        if (_starGraph != null)
          _chartCard(
            title: AppStrings.t(AppStringKeys.monetizationStarsRevenue),
            data: _starGraph,
            zoomLoader: _zoomStarGraph,
          ),
        _infoCard(),
        _transactionsSection(),
        if (_inHasMore || _outHasMore || _loadingMore || _loadMoreFailed)
          AutoPaginationTrigger(
            hasMore: _inHasMore || _outHasMore,
            loading: _loadingMore,
            failed: _loadMoreFailed,
            pageKey: '$_inOffset|$_outOffset',
            onLoadMore: _loadMoreTransactions,
            onRetry: () => unawaited(_loadMoreTransactions()),
          ),
      ],
    );
  }

  Widget _balanceCard({
    required String title,
    required String balance,
    required String usd,
    required String? withdrawLabel,
    required VoidCallback? onWithdraw,
    Widget? trailingButton,
  }) {
    final c = context.colors;
    return glassCard(
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: AppTextStyle.footnote(
                c.textSecondary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              balance,
              style: AppTextStyle.display(
                c.textPrimary,
                weight: AppTextWeight.bold,
              ),
            ),
            Text(usd, style: AppTextStyle.footnote(c.textSecondary)),
            const SizedBox(height: 10),
            Row(
              children: [
                if (withdrawLabel != null && onWithdraw != null)
                  NavoGlassButton(
                    prominent: true,
                    onPressed: onWithdraw,
                    child: Text(withdrawLabel),
                  ),
                if (trailingButton != null) ...[
                  const SizedBox(width: 8),
                  trailingButton,
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tonCard(ChatRevenueAmount amount) {
    final available = amount.available;
    // TDLib usd_rate = USD 美分/nanoton：美元 = nanoton × rate ÷ 100。
    final usd = _usdLabel(_chatUsdRate, available);
    return _balanceCard(
      title: AppStrings.t(AppStringKeys.monetizationAvailableReward),
      balance: '${formatTon(available)} ${amount.cryptocurrency}',
      usd: usd,
      withdrawLabel: AppStrings.t(
        AppStringKeys.monetizationWithdrawViaFragment,
      ),
      onWithdraw: _withdrawTon,
    );
  }

  Widget _starsCard(StarRevenueStatus status) {
    // TDLib usd_rate = USD 美分/星：美元 = 星数 × rate ÷ 100。
    final usd = _usdLabel(_starUsdRate, status.available);
    return _balanceCard(
      title: AppStrings.t(AppStringKeys.monetizationAvailableBalance),
      balance: '⭐ ${formatStarsCount(status.available)}',
      usd: usd,
      withdrawLabel: AppStrings.t(
        AppStringKeys.monetizationWithdrawViaFragment,
      ),
      onWithdraw: _withdrawStars,
      trailingButton: NavoGlassButton(
        onPressed: _openAds,
        child: Text(AppStrings.t(AppStringKeys.monetizationBuyAds)),
      ),
    );
  }

  Widget _chartCard({
    required String title,
    required StatsGraphData? data,
    Future<StatsGraphData?> Function(String token, int x)? zoomLoader,
    String Function(num value)? valueFormatter,
    bool showRangeTimeline = true,
    bool showTimelineLabels = true,
  }) {
    final c = context.colors;
    return glassCard(
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                title,
                style: AppTextStyle.body(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
            if (data == null)
              SizedBox(
                height: 120,
                child: Center(
                  child: Text(
                    AppStrings.t(AppStringKeys.monetizationNoData),
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
                ),
              )
            else
              StatisticsChart(
                data: data,
                zoomLoader: zoomLoader,
                valueFormatter: valueFormatter,
                showRangeTimeline: showRangeTimeline,
                showTimelineLabels: showTimelineLabels,
              ),
          ],
        ),
      ),
    );
  }

  /// Precise TON chart values: up to 6 decimals, trailing zeros trimmed.
  String _tonChartValue(num value) {
    var text = value.toStringAsFixed(6);
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '');
      if (text.endsWith('.')) {
        text = text.substring(0, text.length - 1);
      }
    }
    return text;
  }

  Widget _overviewCard({
    required StarRevenueStatus? starStatus,
    required ChatRevenueAmount? chatAmount,
  }) {
    final c = context.colors;
    final stars = starStatus;
    final ton = chatAmount;
    final claimable = _parts([
      if (stars != null && stars.available > 0) '⭐ ${stars.available}',
      if (ton != null && ton.available > 0)
        '${formatTon(ton.available)} ${ton.cryptocurrency}',
    ]);
    final total = _parts([
      if (stars != null && stars.total > 0) '⭐ ${stars.total}',
      if (ton != null && ton.total > 0)
        '${formatTon(ton.total)} ${ton.cryptocurrency}',
    ]);
    final withdrawn = _parts([
      if (stars != null && stars.total > stars.current)
        '⭐ ${stars.total - stars.current}',
      if (ton != null && ton.total > ton.balance)
        '${formatTon(ton.total - ton.balance)} ${ton.cryptocurrency}',
    ]);
    return glassCard(
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(AppStringKeys.monetizationOverview),
              style: AppTextStyle.body(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 8),
            _overviewRow(
              AppStrings.t(AppStringKeys.monetizationClaimable),
              claimable,
            ),
            _overviewRow(
              AppStrings.t(AppStringKeys.monetizationTotalEarned),
              total,
            ),
            _overviewRow(
              AppStrings.t(AppStringKeys.monetizationWithdrawnTotal),
              withdrawn,
            ),
          ],
        ),
      ),
    );
  }

  Widget _overviewRow(String label, String value) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: AppTextStyle.footnote(c.textSecondary)),
          ),
          Text(
            value.isEmpty ? '—' : value,
            style: AppTextStyle.body(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ],
      ),
    );
  }

  String _parts(List<String> values) => values.join(' · ');

  /// TDLib usd_rate 为美分单位：USD = amount × rate ÷ 100，显示 3 位小数。
  String _usdLabel(double usdRate, int amount) =>
      '\$${((usdRate * amount) / 100).toStringAsFixed(3)}';

  DateTime _dataEnd(StatsGraphData data) {
    if (data.x.isEmpty) return DateTime.now();
    return DateTime.fromMillisecondsSinceEpoch(data.x.last.toInt());
  }

  StatsGraphData? _impressionsSlice() {
    final data = _impressionsGraph;
    if (data == null) return null;
    final anchor = _dataEnd(data);
    // 官方直接展示近两周（本周 + 上周）对比。
    return data.slice(anchor.subtract(const Duration(days: 14)), anchor);
  }

  Future<StatsGraphData?> _zoomStarGraph(String token, int x) async {
    try {
      final res = await _client.query({
        '@type': 'getStatisticalGraph',
        'chat_id': _ownerId,
        'token': token,
        'x': x,
      });
      if (res.type == 'statisticalGraphData') {
        return StatsGraphData.tryParse(res.str('json_data') ?? '');
      }
    } catch (_) {}
    return null;
  }

  Widget _infoCard() {
    final c = context.colors;
    return glassCard(
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          AppStrings.t(AppStringKeys.monetizationWithdrawInfo),
          style: AppTextStyle.footnote(c.textSecondary).copyWith(height: 1.35),
        ),
      ),
    );
  }

  Widget _transactionsSection() {
    final c = context.colors;
    final visible = switch (_txTab) {
      1 => _transactions.where(
        (t) => t.direction == MonetizationTxDirection.incoming,
      ),
      2 => _transactions.where(
        (t) => t.direction == MonetizationTxDirection.outgoing,
      ),
      _ => _transactions,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
          child: Text(
            AppStrings.t(AppStringKeys.monetizationTransactions),
            style: AppTextStyle.body(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: _txTabs(),
        ),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                AppStrings.t(AppStringKeys.monetizationEmptyTransactions),
                style: AppTextStyle.callout(c.textSecondary),
              ),
            ),
          )
        else
          for (final tx in visible) _txTile(tx),
      ],
    );
  }

  Widget _txTabs() {
    final c = context.colors;
    final labels = [
      AppStrings.t(AppStringKeys.monetizationTxAll),
      AppStrings.t(AppStringKeys.monetizationTxIncoming),
      AppStrings.t(AppStringKeys.monetizationTxOutgoing),
    ];
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.control),
              onTap: () => setState(() => _txTab = i),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: i == _txTab
                      ? context.colors.action.withValues(alpha: 0.14)
                      : null,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: Text(
                  labels[i],
                  style: AppTextStyle.footnote(
                    i == _txTab ? context.colors.action : c.textSecondary,
                    weight: i == _txTab
                        ? AppTextWeight.semibold
                        : AppTextWeight.regular,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _txTile(MonetizationTransaction tx) {
    final c = context.colors;
    // TDLib 星星交易金额带符号（支出/提现为负）；符号以金额为准，避免重复。
    final sign = tx.amount < 0 ? '-' : '+';
    final amount = tx.amount.abs();
    unawaited(_resolveCounterpart(tx));
    return InkWell(
      onTap: () => _onTxTap(tx),
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: glassCard(
        enableBlur: false,
        borderRadius: BorderRadius.circular(AppRadius.control),
        margin: const EdgeInsets.only(bottom: 6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Text(tx.currency, style: AppTextStyle.title(c.textPrimary)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _txTitle(tx),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(
                        c.textPrimary,
                        weight: AppTextWeight.medium,
                      ),
                    ),
                    if (tx.date > 0)
                      Text(
                        DateText.listLabel(tx.date),
                        style: AppTextStyle.footnote(c.textTertiary),
                      ),
                  ],
                ),
              ),
              Text(
                // 交易金额精确显示（不缩写 K/M），与总揽一致。
                '$sign$amount',
                style: AppTextStyle.body(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _txLabel(MonetizationTxKind kind) {
    final key = switch (kind) {
      MonetizationTxKind.sale => AppStringKeys.monetizationTxSale,
      MonetizationTxKind.purchase => AppStringKeys.monetizationTxPurchase,
      MonetizationTxKind.subscription =>
        AppStringKeys.monetizationTxSubscription,
      MonetizationTxKind.withdrawal => AppStringKeys.monetizationTxWithdrawal,
      MonetizationTxKind.deposit => AppStringKeys.monetizationTxDeposit,
      MonetizationTxKind.gift => AppStringKeys.monetizationTxGift,
      MonetizationTxKind.ads => AppStringKeys.monetizationBuyAds,
      MonetizationTxKind.refund => AppStringKeys.monetizationTxRefund,
      MonetizationTxKind.other => AppStringKeys.monetizationTxOther,
    };
    return AppStrings.t(key);
  }

  /// Specific row title: counterpart name + action label when known.
  String _txTitle(MonetizationTransaction tx) {
    final label = _txLabel(tx.kind);
    final id = tx.counterpartId;
    final name = id != null ? _counterpartNames[id] : null;
    if (name == null || name.isEmpty) return label;
    return '$name · $label';
  }

  /// Lazily resolves the counterpart (user/chat) name for specific titles.
  Future<void> _resolveCounterpart(MonetizationTransaction tx) async {
    final id = tx.counterpartId;
    if (id == null || _counterpartNames.containsKey(id)) return;
    try {
      final String name;
      if (tx.counterpartIsUser) {
        final user = await TelegramEntityStore.shared.getUser(id);
        name = TDParse.userName(user);
      } else {
        final cached = TelegramEntityStore.shared.cached(
          TelegramEntityType.chat,
          id,
        );
        final raw =
            cached ??
            await TdClient.shared.query({'@type': 'getChat', 'chat_id': id});
        name = raw.str('title') ?? '';
      }
      if (name.isEmpty || !mounted) return;
      setState(() => _counterpartNames[id] = name);
    } catch (_) {}
  }
}

/// Sunday 00:00 local of the week containing [date] (official week start).
DateTime startOfWeek(DateTime date) {
  final day = DateTime(date.year, date.month, date.day);
  return day.subtract(Duration(days: day.weekday % 7));
}
