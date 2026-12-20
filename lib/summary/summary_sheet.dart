//
//  summary_sheet.dart
//
//  Bottom sheet: time-range presets, structured card UI, copy/forward/image.
//

import 'dart:async';
import '../auth/local_account_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../ai/ai_gateway.dart';
import '../chat/chat_picker_view.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../platform/permission_settings_guide.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import 'summary_api.dart';
import 'summary_controller.dart';
import 'summary_history.dart';
import 'summary_result.dart';
import 'summary_settings_view.dart';
import 'summary_share_card.dart';
import 'summary_share_render.dart';
import 'package:navo/app/navo_router.dart';

Future<void> showChatSummarySheet(
  BuildContext context, {
  required int chatId,
  required String chatTitle,
}) {
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => _SummarySheet(chatId: chatId, chatTitle: chatTitle),
  );
}

class _SummarySheet extends StatefulWidget {
  const _SummarySheet({required this.chatId, required this.chatTitle});

  final int chatId;
  final String chatTitle;

  @override
  State<_SummarySheet> createState() => _SummarySheetState();
}

class _SummarySheetState extends State<_SummarySheet> {
  late final _slot = TdClient.shared.activeSlot;
  late final _clientId = TdClient.shared.requestClientId;
  late final _accountRevision = LocalAccountScope.shared.revision;
  int _runRevision = 0;
  bool get _ownsAccount =>
      mounted &&
      _accountRevision == LocalAccountScope.shared.revision &&
      TdClient.shared.isClientActiveForSlot(_slot, _clientId);
  bool _loading = false;
  bool _sharingImage = false;
  bool _sparseRange = false;
  bool _streaming = false;
  String _streamText = '';
  int _sourceMessageCount = 0;
  bool _contextLimited = false;
  SummaryResult? _result;
  String? _error;
  StreamSubscription<String>? _streamSub;
  Completer<SummaryResult>? _streamResult;

  void _accountScopeChanged() {
    if (!mounted || _ownsAccount) return;
    unawaited(_streamSub?.cancel());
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

  SummaryTimeRange _range = SummaryTimeRange.hours24;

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
      _sparseRange = false;
    });

    try {
      final bundle = await TdClient.shared.runWithClient(
        _clientId,
        () => fetchSummaryHistory(
          chatId: widget.chatId,
          range: _range,
          assertCurrent: () {
            if (!current()) throw StateError('Summary cancelled');
          },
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

      final cacheId = bundle.lastMessageId;
      final inputLines = SummaryApi.prepareLines(bundle.lines);
      final limited =
          bundle.truncated ||
          inputLines.length < bundle.lines.length ||
          inputLines.any((line) => line.contains('[message shortened]'));
      final fingerprint = SummaryApi.contextFingerprint(
        controller: summary,
        lines: bundle.lines,
        languageCode: summaryUiLanguageCode(),
        chatTitle: widget.chatTitle,
      );
      if (!force) {
        final cached = summary.cachedSummary(
          chatId: widget.chatId,
          lastMessageId: cacheId,
          range: _range,
          contextFingerprint: fingerprint,
        );
        if (cached != null) {
          setState(() {
            _loading = false;
            _result = cached;
            _sparseRange = bundle.sparse;
            _sourceMessageCount = inputLines.length;
            _contextLimited = limited;
          });
          return;
        }
      }

      final result = await _summarizeStreaming(summary, bundle);
      if (!current()) return;
      summary.putCache(
        chatId: widget.chatId,
        lastMessageId: cacheId,
        range: _range,
        result: result,
        contextFingerprint: fingerprint,
      );
      if (!_ownsAccount) return;
      setState(() {
        _loading = false;
        _streaming = false;
        _streamText = '';
        _result = result;
        _sparseRange = bundle.sparse;
        _sourceMessageCount = inputLines.length;
        _contextLimited = limited;
      });
    } catch (error) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _streaming = false;
        _error = _classifyError(error);
      });
    }
  }

  Future<SummaryResult> _summarizeStreaming(
    SummaryController summary,
    SummaryHistoryBundle bundle,
  ) async {
    final completer = Completer<SummaryResult>();
    _streamResult = completer;
    final buffer = StringBuffer();
    final revision = _runRevision;
    bool current() => _ownsAccount && _runRevision == revision;
    Timer? refresh;
    setState(() {
      _streaming = true;
      _streamText = '';
    });
    final sub =
        SummaryApi.summarizeStream(
          controller: summary,
          lines: bundle.lines,
          languageCode: summaryUiLanguageCode(),
          chatTitle: widget.chatTitle,
          rangeHint: _rangeLabel(_range),
        ).listen(
          (delta) {
            buffer.write(delta);
            if (!current()) return;
            refresh ??= Timer(const Duration(milliseconds: 80), () {
              refresh = null;
              if (current()) setState(() => _streamText = buffer.toString());
            });
          },
          onError: (Object e) {
            if (!completer.isCompleted) completer.completeError(e);
          },
          onDone: () {
            if (completer.isCompleted) return;
            try {
              final result = SummaryResult.parse(buffer.toString());
              if (result.raw.isEmpty) throw SummaryApiException('empty');
              completer.complete(result);
            } catch (e) {
              completer.completeError(e);
            }
          },
        );
    _streamSub = sub;
    try {
      return await completer.future;
    } finally {
      refresh?.cancel();
      if (identical(_streamResult, completer)) {
        _streamResult = null;
        _streamSub = null;
      }
      await sub.cancel();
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
      _error = _result == null ? 'cancelled' : null;
    });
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
    if (error is SummaryApiException) return error.message;
    return 'failed';
  }

  String _errorText(String code) {
    return switch (code) {
      'not_configured' => AppStrings.t(AppStringKeys.summaryNeedSetup),
      'empty' => AppStrings.t(AppStringKeys.summaryEmpty),
      'cancelled' => AppStrings.t(AppStringKeys.summaryCancelled),
      'timeout' => AppStrings.t(AppStringKeys.summaryTimeout),
      'network' => AppStrings.t(AppStringKeys.aiErrorNetwork),
      'auth' => AppStrings.t(AppStringKeys.aiErrorAuth),
      'quota' => AppStrings.t(AppStringKeys.aiErrorQuota),
      'model_not_found' => AppStrings.t(AppStringKeys.aiErrorModel),
      'rate_limited' => AppStrings.t(AppStringKeys.aiErrorRateLimited),
      'failed' => AppStrings.t(AppStringKeys.aiErrorServer),
      _ => AppStrings.t(AppStringKeys.summaryFailed, {'value1': code}),
    };
  }

  bool get _shouldCheckSettings =>
      const {'not_configured', 'auth', 'model_not_found'}.contains(_error);

  Future<void> _openSettingsAndRetry() async {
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

  String _summaryBody(SummaryResult result, {String footer = ''}) {
    return result.formatShareText(
      chatTitle: widget.chatTitle,
      rangeLabel: _rangeLabel(_range),
      footer: footer,
    );
  }

  Future<void> _copy() async {
    final result = _result;
    if (result == null) return;
    await Clipboard.setData(ClipboardData(text: _summaryBody(result)));
    if (!_ownsAccount) return;
    showToast(context, AppStringKeys.summaryCopied);
  }

  Future<void> _forward() async {
    final result = _result;
    if (result == null) return;
    final target = await NavoRouter.pushPage<ChatSummary>(
      context,
      const ChatPickerView(title: AppStringKeys.chatForwardToTitle),
    );
    if (target == null || !mounted) return;

    try {
      await TdClient.shared.query({
        '@type': 'sendMessage',
        'chat_id': target.id,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {
            '@type': 'formattedText',
            'text': _summaryBody(
              result,
              footer: AppStrings.t(AppStringKeys.summaryShareFooter),
            ),
          },
        },
      });
      if (!_ownsAccount) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatForwardedToName, {
          'value1': target.title,
        }),
      );
    } catch (e) {
      if (!_ownsAccount) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatForwardFailed, {'value1': e}),
      );
    }
  }

  Future<void> _shareImage() async {
    final result = _result;
    if (result == null || _sharingImage) return;
    setState(() => _sharingImage = true);
    try {
      final brand = context.read<ThemeController>().brandColor;
      final png = await buildSummarySharePng(
        result: result,
        chatTitle: widget.chatTitle,
        rangeLabel: _rangeLabel(_range),
        brandColor: brand,
        todoLabel: AppStrings.t(AppStringKeys.summaryTodoLabel),
        brightness: Theme.of(context).brightness,
      );
      if (png == null || png.isEmpty) {
        debugPrint('summary share: headless render returned null');
        if (_ownsAccount) {
          showToast(context, AppStringKeys.summaryShareImageFailed);
        }
        return;
      }
      final stem = widget.chatTitle.trim().isEmpty
          ? 'navo-summary'
          : 'navo-summary-${widget.chatTitle.trim()}';
      final shareErr = await shareSummaryPng(png, suggestedName: stem);
      if (!_ownsAccount) return;
      if (shareErr == null || shareErr == 'cancelled') {
        // System share sheet handled it (or user dismissed). No toast —
        // avoids stacking on top of the OS sheet.
        return;
      }
      // Share unavailable / failed → fall back to save-to-device.
      debugPrint(
        'summary share: share failed ($shareErr), falling back to save',
      );
      if (await PermissionSettingsGuide.explainPriorDenial(
        context,
        DevicePermission.photos,
      )) {
        return;
      }
      final err = await saveSummaryPng(png, suggestedName: stem);
      if (!_ownsAccount) return;
      if (err == null) {
        showToast(context, AppStringKeys.summaryShareImageSaved);
      } else if (err == 'cancelled') {
        // user dismissed save dialog
      } else if (err == 'permission_denied') {
        debugPrint('summary share: gallery permission denied');
        showToast(context, AppStringKeys.summaryShareImageFailed);
      } else {
        debugPrint('summary share: save failed: $err');
        showToast(context, AppStringKeys.summaryShareImageFailed);
      }
    } catch (e, st) {
      debugPrint('summary share: unexpected error: $e\n$st');
      if (_ownsAccount) {
        showToast(context, AppStringKeys.summaryShareImageFailed);
      }
    } finally {
      if (_ownsAccount) setState(() => _sharingImage = false);
    }
  }

  void _onRangeChanged(SummaryTimeRange range) {
    if (_range == range || _loading) return;
    setState(() {
      _range = range;
      _result = null;
      _error = null;
      _sourceMessageCount = 0;
      _contextLimited = false;
    });
    unawaited(_run(force: true));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final brand = context.watch<ThemeController>().brandColor;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final hasResult = _result != null && !_loading;
    final maxH =
        MediaQuery.of(context).size.height * AppMetric.sheetMaxHeightFraction;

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
                AppStrings.t(AppStringKeys.summarySheetTitle),
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              if (widget.chatTitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  widget.chatTitle,
                  style: AppTextStyle.footnote(c.textSecondary),
                ),
              ],
              const SizedBox(height: 12),
              _rangeSelector(c, brand),
              if (_error != null && _result != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorText(_error!),
                  style: AppTextStyle.footnote(c.textSecondary),
                ),
              ],
              if (_loading)
                TextButton(
                  onPressed: _cancelRun,
                  child: Text(AppStrings.t(AppStringKeys.countryPickerCancel)),
                ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(child: _body(c, brand, hasResult)),
              ),
              const SizedBox(height: 14),
              _actions(hasResult),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rangeSelector(AppColors c, Color brand) {
    Widget chip(SummaryTimeRange range) {
      final selected = _range == range;
      return Expanded(
        child: GestureDetector(
          onTap: _loading ? null : () => _onRangeChanged(range),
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

  Widget _body(AppColors c, Color brand, bool hasResult) {
    if (_streaming && _streamText.isNotEmpty) {
      return glassCard(
        enableBlur: false,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Padding(
          padding: const EdgeInsets.all(16),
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
                    AppStrings.t(AppStringKeys.aiGenerating),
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
                style: AppTextStyle.callout(
                  c.textPrimary,
                ).copyWith(height: 1.4),
              ),
            ],
          ),
        ),
      );
    }
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.background,
                gradient: c.atmosphere(context, vivid: true),
              ),
              child: const Padding(
                padding: EdgeInsets.all(14),
                child: NavoBusyIndicator(size: 28),
              ),
            ),
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Text(
                AppStrings.t(
                  _streaming
                      ? AppStringKeys.summaryGenerating
                      : AppStringKeys.summaryReadingHistory,
                ),
                style: AppTextStyle.callout(c.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    if (_error != null && _result == null) {
      return Text(
        _errorText(_error!),
        style: AppTextStyle.callout(c.textSecondary).copyWith(height: 1.4),
      );
    }

    if (!hasResult || _result == null) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_sourceMessageCount > 0) ...[
                  Text(
                    AppStrings.t(AppStringKeys.summarySourceCoverage, {
                      'value1': '$_sourceMessageCount',
                    }),
                    style: AppTextStyle.tiny(c.textTertiary),
                  ),
                  if (_contextLimited)
                    Text(
                      AppStrings.t(AppStringKeys.summaryContextLimited),
                      style: AppTextStyle.tiny(c.textTertiary),
                    ),
                  const SizedBox(height: 4),
                ],
                Text(
                  AppStrings.t(AppStringKeys.aiGeneratedLabel),
                  style: AppTextStyle.tiny(c.textTertiary),
                ),
              ],
            ),
          ),
        ),
        if (_sparseRange) ...[
          Text(
            AppStrings.t(AppStringKeys.summarySparseRange),
            style: AppTextStyle.caption(c.textTertiary),
          ),
          const SizedBox(height: 8),
        ],
        MotionCue(
          initial: true,
          kind: MotionKind.enter,
          child: SummaryShareCard(
            result: _result!,
            chatTitle: widget.chatTitle,
            rangeLabel: _rangeLabel(_range),
            brandColor: brand,
            todoLabel: AppStrings.t(AppStringKeys.summaryTodoLabel),
          ),
        ),
      ],
    );
  }

  Widget _actions(bool hasResult) {
    if (_loading) return const SizedBox.shrink();
    if (_error == 'not_configured') {
      return NavoGlassButton(
        prominent: true,
        onPressed: _openSettingsAndRetry,
        child: Text(AppStrings.t(AppStringKeys.summaryOpenSettings)),
      );
    }

    if (hasResult) {
      return Column(
        children: [
          Row(
            children: [
              Expanded(
                child: NavoGlassButton(
                  onPressed: _copy,
                  child: Text(AppStrings.t(AppStringKeys.summaryCopy)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: NavoGlassButton(
                  onPressed: _forward,
                  child: Text(AppStrings.t(AppStringKeys.messageActionForward)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: NavoGlassButton(
                  prominent: true,
                  onPressed: _sharingImage ? null : _shareImage,
                  child: _sharingImage
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(AppStrings.t(AppStringKeys.summaryShareImage)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _loading ? null : () => _run(force: true),
            child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
          ),
        ],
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
            onPressed: _shouldCheckSettings
                ? _openSettingsAndRetry
                : () => Navigator.of(context).pop(),
            child: Text(
              AppStrings.t(
                _shouldCheckSettings
                    ? AppStringKeys.summaryOpenSettings
                    : AppStringKeys.confirmOk,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
