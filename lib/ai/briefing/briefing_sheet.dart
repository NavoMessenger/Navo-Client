//
//  briefing_sheet.dart
//
//  Bottom sheet + dismissible banner entry for unread briefings.
//

import 'dart:async';
import 'package:navo/components/app_icons.dart';
import '../../auth/local_account_scope.dart';
import '../../tdlib/td_client.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../components/confirm_dialog.dart';
import '../../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../../components/toast.dart';
import '../../summary/summary_controller.dart';
import '../../summary/summary_history.dart';
import '../../summary/summary_result.dart';
import '../../summary/summary_settings_view.dart';
import '../../theme/app_theme.dart';
import '../ai_gateway.dart';
import '../completions_client.dart';
import '../memory/memory_store.dart';
import 'briefing_api.dart';
import 'briefing_controller.dart';
import 'briefing_history.dart';
import 'briefing_result.dart';
import 'package:navo/app/navo_router.dart';

Future<void> showChatBriefingSheet(
  BuildContext context, {
  required int chatId,
  required String chatTitle,
  required int unreadCount,
  required int lastReadInboxId,
}) {
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => _BriefingSheet(
      chatId: chatId,
      chatTitle: chatTitle,
      unreadCount: unreadCount,
      lastReadInboxId: lastReadInboxId,
    ),
  );
}

class _BriefingSheet extends StatefulWidget {
  const _BriefingSheet({
    required this.chatId,
    required this.chatTitle,
    required this.unreadCount,
    required this.lastReadInboxId,
  });

  final int chatId;
  final String chatTitle;
  final int unreadCount;
  final int lastReadInboxId;

  @override
  State<_BriefingSheet> createState() => _BriefingSheetState();
}

class _BriefingSheetState extends State<_BriefingSheet> {
  late final _slot = TdClient.shared.activeSlot;
  late final _clientId = TdClient.shared.requestClientId;
  late final _accountRevision = LocalAccountScope.shared.revision;
  int _runRevision = 0;
  bool get _ownsAccount =>
      mounted &&
      _accountRevision == LocalAccountScope.shared.revision &&
      TdClient.shared.isClientActiveForSlot(_slot, _clientId);
  bool _loading = false;
  bool _streaming = false;
  String _streamText = '';
  String? _chunkProgress;
  int _truncatedCount = 0;
  BriefingResult? _result;
  String? _error;
  int _cacheId = 0;
  SummaryTimeRange _range = SummaryTimeRange.recent80;
  StreamSubscription<String>? _streamSub;
  Completer<BriefingResult>? _streamResult;

  void _accountScopeChanged() {
    if (!mounted || _ownsAccount) return;
    final pending = _streamResult;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(StateError('Account changed'));
    }
    setState(() {
      _result = null;
      _streamText = '';
      _loading = false;
      _streaming = false;
    });
  }

  @override
  void initState() {
    super.initState();
    // Capture ownership before receiving any account-change callbacks.
    final _ = _accountRevision;
    LocalAccountScope.shared.addListener(_accountScopeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    LocalAccountScope.shared.removeListener(_accountScopeChanged);
    final pending = _streamResult;
    if (pending != null && !pending.isCompleted)
      pending.completeError(StateError('Sheet disposed'));
    _streamSub?.cancel();
    super.dispose();
  }

  String _rangeLabel(SummaryTimeRange range) => switch (range) {
    SummaryTimeRange.hours24 => AppStrings.t(AppStringKeys.summaryRange24h),
    SummaryTimeRange.days7 => AppStrings.t(AppStringKeys.summaryRange7d),
    SummaryTimeRange.recent80 => AppStrings.t(AppStringKeys.summaryRangeRecent),
  };

  Future<void> _run({bool force = false}) async {
    if (!_ownsAccount) return;
    final revision = ++_runRevision;
    bool current() => _ownsAccount && revision == _runRevision;
    final summary = context.read<SummaryController>();
    final cache = context.read<BriefingController>();
    final memory = context.read<ChatMemoryStore>();
    if (!summary.isConfigured) {
      setState(() {
        _error = 'not_configured';
        _result = null;
        _loading = false;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final bundle = await TdClient.shared.runWithClient(
        _clientId,
        () => fetchBriefingHistory(
          chatId: widget.chatId,
          lastReadInboxId: widget.lastReadInboxId,
          range: _range,
        ),
      );
      if (!current()) return;
      if (bundle.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'empty';
        });
        return;
      }
      _cacheId = bundle.lastMessageId;
      if (!force && _range == SummaryTimeRange.recent80) {
        final cached = cache.cached(
          chatId: widget.chatId,
          lastUnreadId: _cacheId,
        );
        if (cached != null) {
          setState(() {
            _loading = false;
            _result = cached;
          });
          return;
        }
      }

      final result = await _generateStreaming(summary, bundle);
      if (!current()) return;
      if (_range == SummaryTimeRange.recent80) {
        cache.put(
          chatId: widget.chatId,
          lastUnreadId: _cacheId,
          result: result,
        );
      }
      _truncatedCount = bundle.truncated ? bundle.lines.length : 0;

      // Auto-seed session memory from "For you" when empty.
      if (!memory.hasNotes(widget.chatId) && result.forYou.isNotEmpty) {
        final first = result.forYou.firstWhere(
          (e) => e.toLowerCase() != 'none',
          orElse: () => '',
        );
        if (first.isNotEmpty) {
          unawaited(memory.setNote(widget.chatId, first));
        }
      }

      if (!_ownsAccount) return;
      setState(() {
        _loading = false;
        _streaming = false;
        _streamText = '';
        _result = result;
      });
    } catch (e) {
      if (!_ownsAccount) return;
      setState(() {
        _loading = false;
        _streaming = false;
        _error = _classifyError(e);
      });
    }
  }

  Future<BriefingResult> _generateStreaming(
    SummaryController summary,
    BriefingHistoryBundle bundle,
  ) async {
    final revision = _runRevision;
    bool current() => _ownsAccount && revision == _runRevision;
    final completer = Completer<BriefingResult>();
    _streamResult = completer;
    final buffer = StringBuffer();
    setState(() {
      _streaming = true;
      _streamText = '';
      _chunkProgress = null;
    });
    final sub =
        BriefingApi.generateFullStream(
          controller: summary,
          lines: bundle.lines,
          languageCode: summaryUiLanguageCode(),
          // 用实际采集到的窗口消息数，而不是调用方传入的显示值（可能过期
          // 或包含被过滤的 Bot 消息），保证模型看到的 “Unread count” 准确。
          unreadCount: bundle.totalCount,
          chatTitle: widget.chatTitle,
          rangeHint: _range == SummaryTimeRange.recent80
              ? null
              : _rangeLabel(_range),
          isCurrent: current,
          onProgress: (done, total) {
            if (!current()) return;
            setState(() {
              _chunkProgress = AppStrings.t(
                AppStringKeys.briefingChunkProgress,
                {'value1': '$done', 'value2': '$total'},
              );
            });
          },
        ).listen(
          (delta) {
            buffer.write(delta);
            if (current()) {
              setState(() {
                _streamText = buffer.toString();
                _chunkProgress = null;
              });
            }
          },
          onError: (Object e) {
            if (!completer.isCompleted) completer.completeError(e);
          },
          onDone: () {
            if (completer.isCompleted) return;
            try {
              completer.complete(
                BriefingResult.parse(
                  buffer.toString(),
                  unreadCount: widget.unreadCount,
                ),
              );
            } catch (e) {
              completer.completeError(e);
            }
          },
        );
    _streamSub = sub;
    try {
      return await completer.future;
    } finally {
      if (identical(_streamResult, completer)) {
        _streamResult = null;
        _streamSub = null;
      }
      await sub.cancel();
    }
  }

  String _classifyError(Object error) {
    if (error is AiGatewayException) {
      return switch (error.kind) {
        AiErrorKind.notConfigured => 'not_configured',
        AiErrorKind.empty => 'empty',
        AiErrorKind.timeout => 'timeout',
        AiErrorKind.network => 'network',
        AiErrorKind.auth => 'auth',
        AiErrorKind.quota => 'quota',
        AiErrorKind.modelNotFound => 'model_not_found',
        AiErrorKind.rateLimited => 'rate_limited',
        _ => 'failed',
      };
    }
    if (error is AiCompletionsException) return error.message;
    return 'failed';
  }

  String _errorText(String code) => switch (code) {
    'not_configured' => AppStrings.t(AppStringKeys.summaryNeedSetup),
    'empty' => AppStrings.t(AppStringKeys.briefingEmpty),
    'cancelled' => AppStrings.t(AppStringKeys.summaryCancelled),
    'timeout' => AppStrings.t(AppStringKeys.summaryTimeout),
    'network' => AppStrings.t(AppStringKeys.aiErrorNetwork),
    'auth' => AppStrings.t(AppStringKeys.aiErrorAuth),
    'quota' => AppStrings.t(AppStringKeys.aiErrorQuota),
    'model_not_found' => AppStrings.t(AppStringKeys.aiErrorModel),
    'rate_limited' => AppStrings.t(AppStringKeys.aiErrorRateLimited),
    'failed' => AppStrings.t(AppStringKeys.aiErrorServer),
    _ => AppStrings.t(AppStringKeys.briefingFailed, {'value1': code}),
  };

  Future<void> _copy() async {
    final result = _result;
    if (result == null) return;
    await Clipboard.setData(
      ClipboardData(
        text: result.formatPlain(
          labels: BriefingResult.localizedLabels(summaryUiLanguageCode()),
        ),
      ),
    );
    if (!_ownsAccount) return;
    showToast(context, AppStringKeys.briefingCopied);
  }

  Future<void> _openSettings() async {
    final summary = context.read<SummaryController>();
    final before = (
      summary.isConfigured,
      summary.baseUrl,
      summary.model,
      summary.effectiveApiKey,
    );
    await NavoRouter.pushPage<void>(context, const SummarySettingsView());
    if (_ownsAccount &&
        summary.isConfigured &&
        before !=
            (
              summary.isConfigured,
              summary.baseUrl,
              summary.model,
              summary.effectiveApiKey,
            )) {
      await _run(force: true);
    }
  }

  void _cancelRun() {
    _runRevision++;
    unawaited(_streamSub?.cancel());
    final pending = _streamResult;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        AiGatewayException(AiErrorKind.cancelled, 'cancelled'),
      );
    }
    setState(() {
      _loading = false;
      _streaming = false;
      _streamText = '';
      _chunkProgress = null;
      _error = _result == null ? 'cancelled' : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final brand = context.colors.action;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final maxH = MediaQuery.of(context).size.height * 0.85;
    final result = _result;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.textTertiary.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                AppStrings.t(AppStringKeys.briefingSheetTitle),
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              if (widget.chatTitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                if (_range == SummaryTimeRange.recent80)
                  Text(
                    AppStrings.t(AppStringKeys.briefingMissedCount, {
                      'value1': widget.unreadCount,
                    }),
                    style: AppTextStyle.footnote(c.textSecondary),
                  )
                else
                  Text(
                    _rangeLabel(_range),
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
              ],
              const SizedBox(height: 10),
              _rangeSelector(c, brand),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(child: _body(c, brand, result)),
              ),
              const SizedBox(height: 14),
              _actions(result),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(AppColors c, Color brand, BriefingResult? result) {
    if (_streaming && _streamText.isNotEmpty) {
      return glassSurface(
        semantic: GlassSemantic.card,
        enableBlur: false,
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  _chunkProgress ?? AppStrings.t(AppStringKeys.aiGenerating),
                  style: AppTextStyle.footnote(
                    context.colors.action,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SelectableText(
              _streamText,
              style: AppTextStyle.callout(c.textPrimary).copyWith(height: 1.4),
            ),
          ],
        ),
      );
    }
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(height: 14),
            Text(
              AppStrings.t(AppStringKeys.briefingGenerating),
              style: AppTextStyle.callout(c.textSecondary),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return Text(
        _errorText(_error!),
        style: AppTextStyle.callout(c.textSecondary).copyWith(height: 1.4),
      );
    }
    if (result == null) return const SizedBox.shrink();

    Widget section(String title, List<String> items, Color accent) {
      final filtered = items
          .where((e) => e.trim().isNotEmpty && e.trim().toLowerCase() != 'none')
          .toList();
      if (filtered.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: AppTextStyle.footnote(
                accent,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 6),
            for (final item in filtered)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• $item',
                  style: AppTextStyle.callout(
                    c.textPrimary,
                  ).copyWith(height: 1.35),
                ),
              ),
          ],
        ),
      );
    }

    return glassCard(
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_truncatedCount > 0) ...[
            Text(
              AppStrings.t(AppStringKeys.aiHistoryTruncated, {
                'value1': '$_truncatedCount',
              }),
              style: AppTextStyle.tiny(c.textTertiary),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            AppStrings.t(AppStringKeys.aiGeneratedLabel),
            style: AppTextStyle.tiny(c.textTertiary),
          ),
          const SizedBox(height: 6),
          if (result.headline.trim().isNotEmpty)
            Text(
              result.headline.trim(),
              style: AppTextStyle.bodyLarge(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            )
          else if (result.raw.trim().isNotEmpty)
            Text(
              result.raw.trim(),
              style: AppTextStyle.callout(c.textPrimary).copyWith(height: 1.4),
            ),
          if (result.headline.trim().isNotEmpty ||
              result.forYou.isNotEmpty) ...[
            const SizedBox(height: 12),
            section(
              AppStrings.t(AppStringKeys.briefingForYou),
              result.forYou,
              brand,
            ),
            section(
              AppStrings.t(AppStringKeys.briefingFyi),
              result.fyi,
              c.textSecondary,
            ),
            section(
              AppStrings.t(AppStringKeys.briefingSkip),
              result.skip,
              c.textTertiary,
            ),
          ],
        ],
      ),
    );
  }

  Widget _rangeSelector(AppColors c, Color brand) {
    Widget chip(SummaryTimeRange range) {
      final selected = _range == range;
      return Expanded(
        child: GestureDetector(
          onTap: _loading
              ? null
              : () {
                  if (_range == range) return;
                  setState(() {
                    _range = range;
                    _result = null;
                    _error = null;
                    _truncatedCount = 0;
                  });
                  unawaited(_run(force: true));
                },
          child: AnimatedContainer(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 160),
            ),
            padding: const EdgeInsets.symmetric(vertical: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? brand.withValues(alpha: 0.15)
                  : c.groupedBackground,
              borderRadius: BorderRadius.circular(AppRadius.control),
              border: Border.all(color: selected ? brand : c.divider),
            ),
            child: Text(
              _rangeLabel(range),
              textAlign: TextAlign.center,
              style: AppTextStyle.caption(
                selected ? brand : c.textSecondary,
                weight: selected
                    ? AppTextWeight.semibold
                    : AppTextWeight.medium,
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        chip(SummaryTimeRange.hours24),
        const SizedBox(width: 8),
        chip(SummaryTimeRange.days7),
        const SizedBox(width: 8),
        chip(SummaryTimeRange.recent80),
      ],
    );
  }

  Widget _actions(BriefingResult? result) {
    if (_loading) {
      return TextButton(
        onPressed: _cancelRun,
        child: Text(AppStrings.t(AppStringKeys.countryPickerCancel)),
      );
    }
    if (const {'not_configured', 'auth', 'model_not_found'}.contains(_error)) {
      return NavoGlassButton(
        prominent: true,
        onPressed: _openSettings,
        child: Text(AppStrings.t(AppStringKeys.summaryOpenSettings)),
      );
    }
    return Row(
      children: [
        Expanded(
          child: NavoGlassButton(
            onPressed: _loading ? null : () => _run(force: true),
            child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: NavoGlassButton(
            prominent: true,
            onPressed: result == null || _error != null ? null : _copy,
            child: Text(AppStrings.t(AppStringKeys.summaryCopy)),
          ),
        ),
      ],
    );
  }
}

/// Compact banner under chat header when there are unread messages.
class BriefingBanner extends StatelessWidget {
  const BriefingBanner({
    super.key,
    required this.unreadCount,
    required this.onOpen,
    required this.onDismiss,
  });

  /// Hide the auto banner when unread is below this — a handful of messages
  /// is not worth a briefing prompt.
  static const int minUnreadToShow = 10;

  final int unreadCount;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final brand = context.colors.action;
    return Material(
      color: brand.withValues(alpha: 0.1),
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(NavoGlyph.wandMagicSparkles, size: 16, color: brand),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppStrings.t(AppStringKeys.briefingBanner, {
                    'value1': unreadCount,
                  }),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote(
                    c.textPrimary,
                    weight: AppTextWeight.medium,
                  ),
                ),
              ),
              Text(
                AppStrings.t(AppStringKeys.briefingOpen),
                style: AppTextStyle.footnote(
                  brand,
                  weight: AppTextWeight.semibold,
                ),
              ),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onDismiss,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(NavoGlyph.xmark, size: 16, color: c.textTertiary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
