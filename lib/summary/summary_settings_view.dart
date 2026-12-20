//
//  summary_settings_view.dart
//
//  OpenAI-compatible endpoint settings for chat AI summaries.
//  Default mode hides endpoint fields; custom mode reveals them.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../ai/ai_gateway.dart';
import '../ai/smart_reply/smart_reply_settings_view.dart';
import '../components/ui_components.dart';
import '../components/navo_glass_components.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'summary_controller.dart';
import 'package:navo/app/navo_router.dart';

class SummarySettingsView extends StatefulWidget {
  const SummarySettingsView({super.key});

  @override
  State<SummarySettingsView> createState() => _SummarySettingsViewState();
}

class _SummarySettingsViewState extends State<SummarySettingsView> {
  late final TextEditingController _baseUrl;
  late final TextEditingController _apiKey;
  late final TextEditingController _model;
  bool _testing = false;
  String? _testResult;
  String? _formError;
  bool _editingCustom = false;

  @override
  void initState() {
    super.initState();
    final c = context.read<SummaryController>();
    _baseUrl = TextEditingController(text: c.customBaseUrl);
    _apiKey = TextEditingController(text: c.apiKey);
    _model = TextEditingController(text: c.customModel);
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _apiKey.dispose();
    _model.dispose();
    super.dispose();
  }

  void _save(SummaryController summary) {
    final saved = summary.saveCustomConfiguration(
      baseUrl: _baseUrl.text,
      model: _model.text,
      apiKey: _apiKey.text,
    );
    setState(() {
      _formError = saved ? null : 'aiCustomInvalid';
      if (saved) {
        _editingCustom = false;
        _testResult = null;
      }
    });
    if (saved) FocusScope.of(context).unfocus();
  }

  void _beginCustomConfig(SummaryController summary) {
    _baseUrl.text = summary.customBaseUrl;
    _model.text = summary.customModel;
    _apiKey.text = summary.apiKey;
    setState(() {
      _editingCustom = true;
      _formError = null;
    });
  }

  Future<void> _testConnection(SummaryController summary) async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      await AiGateway.testConnection(summary);
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = 'ok';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = error is AiGatewayException
            ? _testCode(error.kind)
            : 'failed';
      });
    }
  }

  String _testCode(AiErrorKind kind) => switch (kind) {
    AiErrorKind.notConfigured => 'not_configured',
    AiErrorKind.timeout => 'timeout',
    AiErrorKind.network => 'network',
    AiErrorKind.auth => 'auth',
    AiErrorKind.quota => 'quota',
    AiErrorKind.modelNotFound => 'model_not_found',
    AiErrorKind.rateLimited => 'rate_limited',
    _ => 'failed',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final summary = context.watch<SummaryController>();
    final custom = summary.useCustomConfig;
    final provider = custom
        ? Uri.tryParse(summary.baseUrl)?.host ?? summary.baseUrl
        : 'NVIDIA';

    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.summarySettingsTitle)),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    14,
                    AppSpacing.xxl,
                    24,
                  ),
                  children: [
                    SettingsCard.rows(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                provider.isEmpty
                                    ? AppStrings.t('aiCustomProvider')
                                    : provider,
                                style: AppTextStyle.callout(
                                  c.textPrimary,
                                  weight: AppTextWeight.medium,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                summary.model,
                                style: AppTextStyle.caption(c.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SettingsCard.rows(
                      children: [
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.summarySettingsEnable,
                          ),
                          value: summary.enabled,
                          onChanged: (v) {
                            if (v && !summary.hasConfiguration) {
                              _beginCustomConfig(summary);
                              setState(() => _formError = 'aiCustomInvalid');
                              return;
                            }
                            summary.enabled = v;
                          },
                        ),
                        const InsetDivider(leadingInset: 16),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      AppStrings.t(AppStringKeys.aiUsageTitle),
                                      style: AppTextStyle.callout(
                                        c.textPrimary,
                                        weight: AppTextWeight.medium,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    AppStrings.t(
                                      AppStringKeys.aiUsageRequests,
                                      {
                                        'value1': '${summary.aiUsageRequests}',
                                        'value2':
                                            '${summary.aiUsageRequestLimit}',
                                      },
                                    ),
                                    style: AppTextStyle.caption(c.textTertiary),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: LinearProgressIndicator(
                                  value:
                                      (summary.aiUsageRequests /
                                              summary.aiUsageRequestLimit)
                                          .clamp(0.0, 1.0)
                                          .toDouble(),
                                  minHeight: 6,
                                  backgroundColor: c.divider,
                                  valueColor: AlwaysStoppedAnimation(
                                    context.colors.action,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                AppStrings.t(AppStringKeys.aiUsageChars, {
                                  'value1': _compact(summary.aiUsageChars),
                                  'value2': _compact(summary.aiUsageCharLimit),
                                }),
                                style: AppTextStyle.caption(c.textTertiary),
                              ),
                            ],
                          ),
                        ),
                        const InsetDivider(leadingInset: 16),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: _testResult == null
                                    ? const SizedBox.shrink()
                                    : Text(
                                        _testResult == 'ok'
                                            ? AppStrings.t(
                                                AppStringKeys.aiTestSuccess,
                                              )
                                            : _testErrorText(_testResult!),
                                        style: AppTextStyle.footnote(
                                          _testResult == 'ok'
                                              ? context.colors.action
                                              : c.textSecondary,
                                        ),
                                      ),
                              ),
                              const SizedBox(width: 12),
                              NavoGlassButton(
                                onPressed:
                                    _testing ||
                                        _editingCustom ||
                                        !summary.hasConfiguration
                                    ? null
                                    : () => unawaited(_testConnection(summary)),
                                child: Text(
                                  AppStrings.t(
                                    _testing
                                        ? AppStringKeys.aiTestRunning
                                        : AppStringKeys.aiTestConnection,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const InsetDivider(leadingInset: 16),
                        SettingsRow(
                          title: AppStringKeys.smartReplyTitle,
                          onTap: () {
                            NavoRouter.pushPage<void>(
                              context,
                              const SmartReplySettingsView(),
                            );
                          },
                          height: 52,
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                      child: Text(
                        AppStrings.t(AppStringKeys.aiAssistantPrivacy),
                        style: AppTextStyle.caption(
                          c.textTertiary,
                        ).copyWith(height: 1.35),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                      child: Text(
                        AppStrings.t(
                          _editingCustom
                              ? AppStringKeys.summarySettingsCustomHint
                              : summary.hasBuiltinCredential
                              ? AppStringKeys.summarySettingsBuiltinHint
                              : AppStringKeys.summarySettingsHint,
                        ),
                        style: AppTextStyle.caption(
                          c.textTertiary,
                        ).copyWith(height: 1.35),
                      ),
                    ),
                    if (!_editingCustom) ...[
                      SettingsCard.rows(
                        children: [
                          SettingsRow(
                            title: AppStrings.t(
                              custom
                                  ? 'aiEditCustomProvider'
                                  : AppStringKeys.summarySettingsUseCustom,
                            ),
                            onTap: _testing
                                ? null
                                : () => _beginCustomConfig(summary),
                            height: 52,
                          ),
                          if (custom && summary.hasBuiltinCredential)
                            SettingsRow(
                              title: AppStringKeys.aiUseNvidia,
                              onTap: _testing
                                  ? null
                                  : () {
                                      summary.useCustomConfig = false;
                                      setState(() => _testResult = null);
                                    },
                            ),
                        ],
                      ),
                    ] else ...[
                      SettingsCard(
                        children: [
                          _field(
                            context,
                            label: AppStrings.t(
                              AppStringKeys.summarySettingsBaseUrl,
                            ),
                            controller: _baseUrl,
                            hint: SummaryController.defaultBaseUrl,
                            onChanged: (_) {
                              if (_formError != null)
                                setState(() => _formError = null);
                            },
                          ),
                          const InsetDivider(leadingInset: 16),
                          _field(
                            context,
                            label: AppStrings.t(
                              AppStringKeys.summarySettingsApiKey,
                            ),
                            controller: _apiKey,
                            obscure: true,
                            hint: AppStrings.t(
                              AppStringKeys.summarySettingsApiKey,
                            ),
                            onChanged: (_) {
                              if (_formError != null)
                                setState(() => _formError = null);
                            },
                          ),
                          const InsetDivider(leadingInset: 16),
                          _field(
                            context,
                            label: AppStrings.t(
                              AppStringKeys.summarySettingsModel,
                            ),
                            controller: _model,
                            hint: SummaryController.defaultModel,
                            onChanged: (_) {
                              if (_formError != null)
                                setState(() => _formError = null);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_formError != null)
                        Text(
                          AppStrings.t(_formError!),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: NavoGlassButton(
                              onPressed: () =>
                                  setState(() => _editingCustom = false),
                              child: Text(
                                AppStrings.t(AppStringKeys.countryPickerCancel),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: NavoGlassButton(
                              prominent: true,
                              onPressed: () => _save(summary),
                              child: Text(
                                AppStrings.t(AppStringKeys.chatAdminsSave),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    required ValueChanged<String> onChanged,
    String hint = '',
    bool obscure = false,
  }) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTextStyle.footnote(c.textSecondary)),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            obscureText: obscure,
            // Allow paste into API key / URL / model; block copy of secrets via
            // selecting is fine for custom keys the user typed themselves.
            onChanged: onChanged,
            style: AppTextStyle.body(c.textPrimary),
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              hintText: hint,
              hintStyle: TextStyle(color: c.textTertiary),
            ),
          ),
        ],
      ),
    );
  }

  String _compact(int value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return '$value';
  }

  String _testErrorText(String code) => switch (code) {
    'not_configured' => AppStrings.t(AppStringKeys.summaryNeedSetup),
    'timeout' => AppStrings.t(AppStringKeys.aiErrorNetwork),
    'network' => AppStrings.t(AppStringKeys.aiErrorNetwork),
    'auth' => AppStrings.t(AppStringKeys.aiErrorAuth),
    'quota' => AppStrings.t(AppStringKeys.aiErrorQuota),
    'model_not_found' => AppStrings.t(AppStringKeys.aiErrorModel),
    'rate_limited' => AppStrings.t(AppStringKeys.aiErrorRateLimited),
    'failed' => AppStrings.t(AppStringKeys.aiErrorServer),
    _ => code,
  };
}
