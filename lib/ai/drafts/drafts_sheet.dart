//
//  drafts_sheet.dart
//
//  Long-press → AI draft replies in three tones → fill composer only.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../components/confirm_dialog.dart';
import '../../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../../summary/summary_controller.dart';
import '../../summary/summary_history.dart';
import '../../summary/summary_settings_view.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../ai_gateway.dart';
import '../../auth/local_account_scope.dart';
import 'drafts_api.dart';
import 'package:navo/app/navo_router.dart';

Future<String?> showAiDraftsSheet(
  BuildContext context, {
  required ChatMessage message,
  required String chatTitle,
  required List<String> contextLines,
}) {
  return showGlassSheet<String>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => _DraftsSheet(
      message: message,
      chatTitle: chatTitle,
      contextLines: contextLines,
    ),
  );
}

class _DraftsSheet extends StatefulWidget {
  const _DraftsSheet({
    required this.message,
    required this.chatTitle,
    required this.contextLines,
  });

  final ChatMessage message;
  final String chatTitle;
  final List<String> contextLines;

  @override
  State<_DraftsSheet> createState() => _DraftsSheetState();
}

class _DraftsSheetState extends State<_DraftsSheet> {
  bool _loading = true;
  String? _error;
  DraftBundle? _bundle;

  StreamSubscription<String>? _request;
  int _generation = 0;
  final _accountRevision = LocalAccountScope.shared.revision;

  @override
  void initState() {
    super.initState();
    LocalAccountScope.shared.addListener(_accountChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    LocalAccountScope.shared.removeListener(_accountChanged);
    unawaited(_request?.cancel());
    super.dispose();
  }

  bool get _currentAccount =>
      LocalAccountScope.shared.revision == _accountRevision;

  void _accountChanged() {
    if (mounted && !_currentAccount) _cancel();
  }

  void _cancel() {
    _generation++;
    unawaited(_request?.cancel());
    _request = null;
    setState(() {
      _loading = false;
      _bundle = null;
      _error = 'cancelled';
    });
  }

  void _run() {
    if (!mounted || !_currentAccount || _request != null) return;
    final summary = context.read<SummaryController>();
    final target = widget.message.text.trim().isNotEmpty
        ? widget.message.text.trim()
        : summaryLineForMessage(widget.message);
    if (!summary.isConfigured || target.isEmpty) {
      setState(() {
        _loading = false;
        _error = summary.isConfigured ? 'empty' : 'not_configured';
      });
      return;
    }
    final generation = ++_generation;
    bool current() => mounted && _currentAccount && generation == _generation;
    setState(() {
      _loading = true;
      _error = null;
      _bundle = null;
    });
    final text = StringBuffer();
    _request =
        DraftsApi.generateStream(
          controller: summary,
          languageCode: summaryUiLanguageCode(),
          targetMessage: target,
          contextLines: widget.contextLines,
          chatTitle: widget.chatTitle,
          senderName: widget.message.senderName,
        ).listen(
          text.write,
          cancelOnError: true,
          onError: (Object error) {
            if (!current()) return;
            setState(() {
              _request = null;
              _loading = false;
              _error = error is AiGatewayException ? error.kind.name : 'server';
            });
          },
          onDone: () {
            if (!current()) return;
            final bundle = DraftsApi.parse(text.toString());
            setState(() {
              _request = null;
              _loading = false;
              _bundle = bundle;
              if (bundle.isEmpty) _error = 'empty';
            });
          },
        );
  }

  bool get _needsSettings => const {
    'not_configured',
    'notConfigured',
    'auth',
    'modelNotFound',
  }.contains(_error);

  Future<void> _openSettings() async {
    final summary = context.read<SummaryController>();
    final before = (
      summary.isConfigured,
      summary.baseUrl,
      summary.model,
      summary.effectiveApiKey,
    );
    await NavoRouter.pushPage<void>(context, const SummarySettingsView());
    if (mounted &&
        _currentAccount &&
        summary.isConfigured &&
        before !=
            (
              summary.isConfigured,
              summary.baseUrl,
              summary.model,
              summary.effectiveApiKey,
            )) {
      _run();
    }
  }

  String _errorText(String code) => AppStrings.t(switch (code) {
    'not_configured' || 'notConfigured' => AppStringKeys.summaryNeedSetup,
    'cancelled' => AppStringKeys.summaryCancelled,
    'empty' => AppStringKeys.draftsEmpty,
    'timeout' => AppStringKeys.summaryTimeout,
    'network' => AppStringKeys.aiErrorNetwork,
    'auth' => AppStringKeys.aiErrorAuth,
    'quota' => AppStringKeys.aiErrorQuota,
    'modelNotFound' => AppStringKeys.aiErrorModel,
    'rateLimited' => AppStringKeys.aiErrorRateLimited,
    _ => AppStringKeys.aiErrorServer,
  });

  void _pick(String text) {
    final t = text.trim();
    if (t.isEmpty || !_currentAccount) return;
    Navigator.of(context).pop(t);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final maxH = MediaQuery.of(context).size.height * 0.8;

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
                AppStrings.t(AppStringKeys.draftsSheetTitle),
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                AppStrings.t(AppStringKeys.draftsHint),
                style: AppTextStyle.footnote(c.textSecondary),
              ),
              const SizedBox(height: 14),
              Flexible(child: SingleChildScrollView(child: _body(c))),
              if (_loading)
                TextButton(
                  onPressed: _cancel,
                  child: Text(AppStrings.t(AppStringKeys.countryPickerCancel)),
                )
              else if (_currentAccount && _needsSettings) ...[
                const SizedBox(height: 12),
                NavoGlassButton(
                  prominent: true,
                  onPressed: _openSettings,
                  child: Text(AppStrings.t(AppStringKeys.summaryOpenSettings)),
                ),
              ] else if (_currentAccount && _error != null) ...[
                const SizedBox(height: 12),
                NavoGlassButton(
                  onPressed: _loading ? null : _run,
                  child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(AppColors c) {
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
              AppStrings.t(AppStringKeys.draftsGenerating),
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
    final bundle = _bundle;
    if (bundle == null || bundle.isEmpty) {
      return Text(
        AppStrings.t(AppStringKeys.draftsEmpty),
        style: AppTextStyle.callout(c.textSecondary),
      );
    }

    Widget card(String title, String body) {
      if (body.trim().isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: glassCard(
          enableBlur: false,
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.control),
              onTap: () => _pick(body),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTextStyle.caption(
                        context.colors.action,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      body.trim(),
                      style: AppTextStyle.body(
                        c.textPrimary,
                      ).copyWith(height: 1.35),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      AppStrings.t(AppStringKeys.draftsUse),
                      style: AppTextStyle.caption(
                        c.textSecondary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        card(AppStrings.t(AppStringKeys.draftsFormal), bundle.formal),
        card(AppStrings.t(AppStringKeys.draftsConcise), bundle.concise),
        card(AppStrings.t(AppStringKeys.draftsFriendly), bundle.friendly),
      ],
    );
  }
}
