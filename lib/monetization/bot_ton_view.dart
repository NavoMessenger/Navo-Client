//
//  bot_ton_view.dart
//
//  Bot / channel TON revenue page (official BotStarsActivity TYPE_TON layout):
//  TON+USD balance card, earnings overview, daily ad-revenue bar chart and a
//  "withdraw via Fragment" button that is always tappable (server-side errors
//  surface as toasts). Data comes from the Navo TDLib fork extension
//  (getPeerTonRevenueStatistics / getTonRevenueWithdrawalUrl). When the
//  runtime tdjson lacks the extension (unpatched library), the page falls
//  back to the unavailable state.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:navo/theme/glass_surface_style.dart';
import '../components/navo_feedback.dart';
import '../components/statistics_chart.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'monetization_models.dart';
import 'withdraw_sheet.dart';

class BotTonView extends StatefulWidget {
  const BotTonView({super.key, required this.userId, this.title});

  final int userId;
  final String? title;

  @override
  State<BotTonView> createState() => _BotTonViewState();
}

class _BotTonViewState extends State<BotTonView> {
  final TdClient _client = TdClient.shared;

  TonRevenueStatistics? _stats;
  StatsGraphData? _graph;
  bool _loading = true;
  bool _failed = false;
  bool _initialized = false;

  Map<String, dynamic> get _owner => {
    '@type': 'messageSenderUser',
    'user_id': widget.userId,
  };

  TonRevenueStatus? get _status => _stats?.status;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // initState 阶段不能读取 Theme.of（inherited widget）；与 Stars 页一致，
    // 在 didChangeDependencies 首次触发加载。
    if (_initialized) return;
    _initialized = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      final res = await _client.query(
        MonetizationApi.peerTonRevenueStatisticsRequest(
          owner: _owner,
          isDark: isDark,
        ),
      );
      final stats = TonRevenueStatistics.fromJson(res);
      final graph = await _resolveGraph(stats?.revenueByDayGraph);
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _graph = graph;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  /// Resolves a `statisticalGraph` payload: inline data parses directly,
  /// async graphs are fetched via getStatisticalGraph (mirrors the Stars page).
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
            'chat_id': widget.userId,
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

  Future<void> _withdraw() async {
    final result = await showWithdrawSheet(
      context: context,
      title: AppStrings.t(AppStringKeys.monetizationWithdrawViaFragment),
      available: 0,
      allowAmount: false,
    );
    if (result == null || !mounted) return;
    try {
      final res = await _client.query(
        MonetizationApi.tonRevenueWithdrawalRequest(
          owner: _owner,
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
      showToast(context, message);
    }
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title:
                  widget.title ??
                  AppStrings.t(AppStringKeys.monetizationTonBalance),
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: NavoBusyIndicator())
                  : _failed
                  ? _unavailable(c)
                  : _content(c),
            ),
          ],
        ),
      ),
    );
  }

  Widget _unavailable(AppColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.monetizationTonUnavailable),
              textAlign: TextAlign.center,
              style: AppTextStyle.body(c.textSecondary).copyWith(height: 1.4),
            ),
            const SizedBox(height: 14),
            NavoGlassButton(
              prominent: true,
              onPressed: () => unawaited(_load()),
              child: Text(AppStrings.t(AppStringKeys.monetizationLoadFailed)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(AppColors c) {
    final status = _status;
    final available = status?.available ?? 0;
    final total = status?.total ?? 0;
    final balance = status?.balance ?? 0;
    final usdRate = _stats?.usdRate ?? 0;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xxl,
        12,
        AppSpacing.xxl,
        32,
      ),
      children: [
        // revenue_by_day_graph 为 nanoton，缩放到 TON 显示（对齐频道页）。
        _chartCard(c, _graph?.scaled(1e-9)),
        const SizedBox(height: 10),
        _balanceCard(c, available, usdRate),
        const SizedBox(height: 10),
        _overviewCard(c, available, total, balance),
        const SizedBox(height: 10),
        _withdrawCard(c),
      ],
    );
  }

  Widget _chartCard(AppColors c, StatsGraphData? data) {
    return glassSurface(
      semantic: GlassSemantic.card,
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              AppStrings.t(AppStringKeys.monetizationAdRevenue),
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
            StatisticsChart(data: data, valueFormatter: _tonChartValue),
        ],
      ),
    );
  }

  /// 精确 TON 图表数值：最多 6 位小数，去尾零。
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

  Widget _balanceCard(AppColors c, int available, double usdRate) {
    return glassSurface(
      semantic: GlassSemantic.card,
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(AppStringKeys.monetizationTonBalance),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            '${formatTon(available)} TON',
            style: AppTextStyle.display(
              c.textPrimary,
              weight: AppTextWeight.bold,
            ),
          ),
          if (usdRate > 0)
            Text(
              _usdLabel(usdRate, available),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
        ],
      ),
    );
  }

  Widget _overviewCard(AppColors c, int available, int total, int balance) {
    return glassSurface(
      semantic: GlassSemantic.card,
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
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
            c,
            AppStrings.t(AppStringKeys.monetizationClaimable),
            '${formatTon(available)} TON',
          ),
          _overviewRow(
            c,
            AppStrings.t(AppStringKeys.monetizationTotalEarned),
            '${formatTon(total)} TON',
          ),
          _overviewRow(
            c,
            AppStrings.t(AppStringKeys.monetizationWithdrawnTotal),
            total > balance ? '${formatTon(total - balance)} TON' : '—',
          ),
        ],
      ),
    );
  }

  Widget _overviewRow(AppColors c, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: AppTextStyle.footnote(c.textSecondary)),
          ),
          Text(
            value,
            style: AppTextStyle.body(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _withdrawCard(AppColors c) {
    return glassSurface(
      semantic: GlassSemantic.card,
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      padding: const EdgeInsets.all(12),
      child: SizedBox(
        width: double.infinity,
        height: 46,
        child: NavoGlassButton(
          prominent: true,
          // 始终可点：余额不足/未开启/冷却等由服务端返回并 toast。
          onPressed: () => unawaited(_withdraw()),
          child: Text(
            AppStrings.t(AppStringKeys.monetizationWithdrawViaFragment),
            style: const TextStyle(
              fontSize: AppTextSize.bodyLarge,
              fontWeight: AppTextWeight.semibold,
            ),
          ),
        ),
      ),
    );
  }

  /// TDLib usd_rate = USD 美分/nanoton：USD = nanoton × rate ÷ 100。
  String _usdLabel(double usdRate, int amount) =>
      '\$${((usdRate * amount) / 100).toStringAsFixed(3)}';
}
