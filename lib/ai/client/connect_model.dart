import 'dart:async';

import 'package:Kelivo/core/providers/model_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/model_spec/model_spec_resolver.dart';
import 'package:Kelivo/features/provider/pages/oauth_provider_detail_page.dart';
import 'package:Kelivo/features/provider/widgets/oauth_login_panel.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:Kelivo/shared/widgets/configurable_avatar.dart';
import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/confirm_dialog.dart' show showGlassSheet;
import '../../components/navo_glass_components.dart';
import '../../components/page_layout.dart';
import '../../components/search_field.dart';
import '../../components/ui_components.dart' show NavigationRow, SettingsCard;
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// Common presets require only a personal credential. Additional endpoints,
/// response protocols and credentials remain in the provider editor.
class ConnectModel extends StatefulWidget {
  const ConnectModel({
    super.key,
    required this.settings,
    required this.openProviders,
    required this.openBudget,
  });
  final SettingsProvider settings;
  final VoidCallback openProviders;
  final Future<void> Function() openBudget;

  @override
  State<ConnectModel> createState() => _ConnectModelState();
}

class _ConnectModelState extends State<ConnectModel> {
  static const _presets = {
    'OpenAI': 'gpt-4o-mini',
    'DeepSeek': 'deepseek-chat',
    'NVIDIA': ProviderConfig.nvidiaModel,
    'Gemini': 'gemini-2.5-flash',
    'Claude': 'claude-sonnet-4-5',
    'OpenRouter': 'openai/gpt-4o-mini',
    'SiliconFlow': 'Qwen/Qwen3-8B',
    'Aliyun': 'qwen-plus',
    'Zhipu': 'glm-4-flash',
    'xAI': 'grok-3-mini',
    'Doubao': '',
    'Moonshot': 'moonshot-v1-8k',
    'Custom': '',
  };
  String _provider = 'OpenAI';
  final _key = TextEditingController();
  final _model = TextEditingController(text: _presets['OpenAI']);
  bool _saving = false;
  bool _hidden = true;
  String? _error;
  final _url = TextEditingController();
  final _urlFocus = FocusNode();
  final _keyFocus = FocusNode();
  final _modelFocus = FocusNode();
  FocusNode? _invalidField;
  CancelToken? _request;
  bool get _busy => _saving || _request != null;
  bool get _manageNvidia =>
      _provider == 'NVIDIA' &&
      (widget.settings.hasCustomNvidia ||
          !widget.settings.hasOnlyNvidiaPlaceholder);
  bool get _custom => _provider == 'Custom';
  String get _endpoint => _custom
      ? _url.text.trim().replaceFirst(RegExp(r'/+$'), '')
      : ProviderConfig.defaultsFor(_provider).baseUrl;

  @override
  void dispose() {
    _request?.cancel();
    _urlFocus.dispose();
    _keyFocus.dispose();
    _modelFocus.dispose();
    _url.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error == null) return;
    setState(() {
      _error = null;
      _invalidField = null;
    });
  }

  void _invalid(FocusNode field, String message) {
    setState(() {
      _invalidField = field;
      _error = message;
    });
    field.requestFocus();
  }

  ProviderConfig? _config({required bool requireModel}) {
    final uri = Uri.tryParse(_endpoint);
    final credential = _key.text.trim();
    final model = _model.text.trim();
    if (uri == null ||
        !ClientAccess.allowedEndpoint(uri) ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.host.trim().isEmpty ||
        _endpoint.contains(RegExp(r'\s'))) {
      _invalid(_urlFocus, 'aiClientEndpointHint');
      return null;
    }
    if ((!ClientAccess.isLoopback(uri) && credential.isEmpty) ||
        credential.contains(RegExp(r'[\r\n]'))) {
      _invalid(_keyFocus, 'aiClientMissingKey');
      return null;
    }
    if (requireModel && model.isEmpty) {
      _invalid(_modelFocus, 'aiClientMissingModel');
      return null;
    }
    final id = _custom ? 'custom-${uri.host}' : _provider;
    final existing = widget.settings.providerConfigs;
    if (_provider == 'NVIDIA' && widget.settings.hasOnlyNvidiaPlaceholder) {
      return ProviderConfig.defaultsFor('NVIDIA').copyWith(
        apiKey: credential,
        enabled: true,
        models: requireModel ? [model] : const [],
      );
    }
    var key = id;
    var index = 1;
    // Never overwrite a configured or imported provider, even when disabled.
    while (existing.containsKey(key) &&
        (existing[key]!.apiKey.isNotEmpty ||
            existing[key]!.apiKeys?.isNotEmpty == true ||
            existing[key]!.models.isNotEmpty ||
            existing[key]!.baseUrl != _endpoint ||
            existing[key]!.proxyEnabled == true ||
            existing[key]!.isOAuth ||
            existing[key]!.customHeaders.isNotEmpty)) {
      key = '$id-${++index}';
    }
    final preset = ProviderConfig.defaultsFor(_custom ? 'OpenAI' : _provider);
    return preset.copyWith(
      id: key,
      name: _custom ? uri.host : preset.name,
      baseUrl: _endpoint,
      apiKey: credential,
      enabled: true,
      models: requireModel ? [model] : const [],
    );
  }

  Future<void> _connectAccount() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final owner = ClientAccess.active;
    if (!_hidden) setState(() => _hidden = true);
    await showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppStrings.t('aiClientSubscription'),
              style: AppTextStyle.title(
                ctx.colors.textPrimary,
                weight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.t('aiClientAccountLimits'),
              style: AppTextStyle.callout(ctx.colors.textSecondary),
            ),
            const SizedBox(height: 14),
            OAuthLoginPanel(
              onViewDetails: (id) {
                if (owner?.valid == true) {
                  unawaited(showOAuthProviderDetails(ctx, id));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    final config = _config(requireModel: true);
    if (config == null) return;
    if (config.usesNvidiaApi &&
        ModelSpecResolver.instance.spec(config, config.models.single).type !=
            ModelType.chat) {
      _invalid(_modelFocus, 'aiClientChooseChat');
      return;
    }
    final settings = widget.settings;
    final owner = ClientAccess.active;
    setState(() {
      _saving = true;
      _error = null;
      _invalidField = null;
      _hidden = true;
    });
    FocusScope.of(context).unfocus();
    try {
      await settings.saveInitialModel(config);
    } catch (_) {
      if (mounted && owner?.valid != false) {
        setState(() => _error = 'aiClientSavedFailed');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _fetch() async {
    if (_busy) return;
    final cfg = _config(requireModel: false);
    if (cfg == null) return;
    final owner = ClientAccess.current;
    if (owner.paused?.call() == true) {
      _clearError();
      setState(() => _error = 'aiClientResumeHint');
      return;
    }
    final token = CancelToken();
    setState(() {
      _invalidField = null;
      _request = token;
      _hidden = true;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    try {
      final models = await ProviderManager.listModels(
        cfg,
        cancelToken: token,
      ).timeout(const Duration(seconds: 20));
      if (!mounted || !owner.valid) return;
      final names =
          models
              .map((m) => m.id.trim())
              .where(
                (v) =>
                    v.isNotEmpty &&
                    (!cfg.usesNvidiaApi ||
                        ModelSpecResolver.instance.spec(cfg, v).type ==
                            ModelType.chat),
              )
              .toSet()
              .toList()
            ..sort();
      if (names.isEmpty) throw const FormatException();
      final picked = await _pick(names, _model.text.trim(), provider: false);
      if (mounted && owner.valid && picked != null) _model.text = picked;
    } catch (_) {
      if (mounted && owner.valid) {
        setState(() {
          _error = owner.paused?.call() == true
              ? 'aiClientResumeHint'
              : 'aiClientFetchError';
        });
      }
    } finally {
      if (!token.isCancelled) token.cancel();
      if (mounted) setState(() => _request = null);
    }
  }

  String _label(String name) =>
      name == 'Custom' ? AppStrings.t('aiClientCustom') : name;

  Widget _logo(String name) => ExcludeSemantics(
    child: name == 'Custom'
        ? SizedBox.square(
            dimension: 34,
            child: Icon(HeroAppIcons.link.data, color: context.colors.action),
          )
        : ConfigurableAvatar(
            name: name,
            size: 34,
            iconScale: .72,
            fallbackAsset: name == 'NVIDIA'
                ? 'packages/Kelivo/assets/icons/nvidia-color.svg'
                : null,
          ),
  );

  Future<void> _chooseProvider() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    if (!_hidden) setState(() => _hidden = true);
    final picked = await _pick(
      _presets.keys.toList(),
      _provider,
      provider: true,
    );
    if (!mounted || picked == null || picked == _provider) return;
    setState(() {
      _provider = picked;
      _key.clear();
      _url.clear();
      _model.text = _presets[picked]!;
      _error = null;
      _invalidField = null;
    });
  }

  Future<String?> _pick(
    List<String> options,
    String current, {
    required bool provider,
  }) {
    var query = '';
    final title = AppStrings.t(
      provider ? 'aiClientSearchProvider' : 'aiClientSearchModel',
    );
    return showGlassSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (ctx, refresh) {
          final c = ctx.colors;
          final pinCustom =
              provider &&
              query.isEmpty &&
              MediaQuery.viewInsetsOf(ctx).bottom == 0 &&
              MediaQuery.sizeOf(ctx).height >= 480;
          final visible = query.isEmpty
              ? (pinCustom
                    ? options.where((v) => v != 'Custom').toList()
                    : options)
              : options
                    .where(
                      (value) => (provider ? _label(value) : value)
                          .toLowerCase()
                          .contains(query),
                    )
                    .toList();
          Widget row(String value) {
            final selected = current == value;
            return Semantics(
              selected: selected,
              child: NavigationRow(
                key: ValueKey('ai-option-$value'),
                showChevron: false,
                leading: provider ? _logo(value) : null,
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        provider ? _label(value) : value,
                        style: AppTextStyle.body(
                          selected ? c.action : c.textPrimary,
                          weight: selected ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(HeroAppIcons.check.data, color: c.action, size: 20),
                  ],
                ),
                onTap: () => Navigator.of(sheet).pop(value),
              ),
            );
          }

          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * .68,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: NavoSearchField(
                    placeholder: title,
                    onChanged: (value) =>
                        refresh(() => query = value.trim().toLowerCase()),
                  ),
                ),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            AppStrings.t('sharedMediaNoMatches'),
                            style: AppTextStyle.body(c.textSecondary),
                          ),
                        )
                      : ListView.builder(
                          key: ValueKey(query),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.only(bottom: 12),
                          itemCount: visible.length,
                          itemBuilder: (_, i) => row(visible[i]),
                        ),
                ),
                if (pinCustom) ...[
                  Divider(height: 1, color: c.divider),
                  row('Custom'),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _field({
    required String id,
    required TextEditingController controller,
    required FocusNode focus,
    required String label,
    String? hint,
    Widget? suffix,
  }) {
    final c = context.colors;
    final isSecret = controller == _key;
    final isUrl = controller == _url;
    final last = controller == _model;
    return TextField(
      key: ValueKey(id),
      controller: controller,
      focusNode: focus,
      obscureText: isSecret && _hidden,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      keyboardType: isUrl ? TextInputType.url : TextInputType.text,
      onSubmitted: (_) {
        if (last) {
          unawaited(_save());
        } else {
          (isUrl ? _keyFocus : _modelFocus).requestFocus();
        }
      },
      enabled: !_busy,
      style: AppTextStyle.body(c.textPrimary),
      onChanged: (_) {
        if (isUrl) {
          setState(() {
            _key.clear();
            _hidden = true;
          });
        }
        _clearError();
      },
      decoration: InputDecoration(
        filled: true,
        fillColor: c.searchFill,
        labelText: label,
        hintText: hint,
        helperText: isUrl ? AppStrings.t('aiClientEndpointHint') : null,
        helperMaxLines: 3,
        errorMaxLines: 3,
        errorText: _invalidField == focus && _error != null
            ? AppStrings.t(_error!)
            : null,
        suffixIcon: suffix,
      ),
    );
  }

  Widget _apiForm(BuildContext context) {
    final c = context.colors;
    final local = ClientAccess.isLoopback(Uri.tryParse(_endpoint) ?? Uri());
    return SettingsCard(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        NavigationRow(
          key: const ValueKey('ai-provider'),
          padding: const EdgeInsets.symmetric(vertical: 12),
          leading: _logo(_provider),
          enabled: !_busy,
          onTap: _chooseProvider,
          title: Semantics(
            label: AppStrings.t('aiClientProvider'),
            child: Text(
              _label(_provider),
              style: AppTextStyle.rowTitle(context),
            ),
          ),
          subtitle: _custom
              ? null
              : Text(
                  _endpoint,
                  style: AppTextStyle.footnote(c.textSecondary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
        ),
        if (!_manageNvidia) ...[
          Divider(height: 1, color: c.divider),
          const SizedBox(height: 18),
          if (_custom) ...[
            _field(
              id: 'ai-endpoint',
              controller: _url,
              focus: _urlFocus,
              label: AppStrings.t('aiClientAddress'),
              hint: 'https://example.com/v1',
            ),
            const SizedBox(height: 14),
          ],
          _field(
            id: 'ai-key',
            controller: _key,
            focus: _keyFocus,
            label: AppStrings.t(local ? 'aiClientOptionalKey' : 'aiClientKey'),
            suffix: IconButton(
              tooltip: AppStrings.t(_hidden ? 'showPassword' : 'hidePassword'),
              onPressed: _busy
                  ? null
                  : () => setState(() => _hidden = !_hidden),
              icon: Icon(
                (_hidden ? HeroAppIcons.eye : HeroAppIcons.eyeSlash).data,
                size: 20,
                color: c.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 16),
          _field(
            id: 'ai-model',
            controller: _model,
            focus: _modelFocus,
            label: AppStrings.t('aiClientModel'),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: const ValueKey('ai-fetch-models'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(44, 44),
                foregroundColor: c.action,
              ),
              onPressed: _busy ? null : _fetch,
              icon: _request != null
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    )
                  : const Icon(Icons.list_alt_rounded, size: 18),
              label: Text(AppStrings.t('aiClientFetch')),
            ),
          ),
          if (_error == 'aiClientResumeHint')
            TextButton.icon(
              onPressed: () async {
                await widget.openBudget();
                if (mounted) _clearError();
              },
              icon: const Icon(Icons.speed_rounded),
              label: Text(AppStrings.t(_error!)),
            )
          else if (_error != null && _invalidField == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  AppStrings.t(_error!),
                  style: AppTextStyle.callout(c.danger),
                ),
              ),
            ),
        ],
        NavoGlassButton(
          key: ValueKey(
            _manageNvidia ? 'ai-manage-nvidia' : 'ai-connect-start',
          ),
          prominent: true,
          height: 48,
          onPressed: _busy
              ? null
              : _manageNvidia
              ? widget.openProviders
              : _save,
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    AppStrings.t(
                      _manageNvidia ? 'aiClientManageNvidia' : 'aiClientStart',
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        child: NavoPageContent(
          maxWidth: 520,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          AppStrings.t('aiClientConnect'),
                          style: AppTextStyle.pageTitle(context),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.action.withValues(alpha: .1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            child: Text(
                              AppStrings.t('plusRecommended'),
                              style: AppTextStyle.footnote(
                                c.action,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t('aiClientApiHint'),
                      style: AppTextStyle.callout(c.textSecondary),
                    ),
                  ],
                ),
              ),
              _apiForm(context),
              const SizedBox(height: 16),
              SettingsCard.rows(
                children: [
                  NavigationRow(
                    key: const ValueKey('ai-connect-account'),
                    enabled: !_busy,
                    leading: Icon(
                      HeroAppIcons.circleUser.data,
                      color: c.action,
                      size: 23,
                    ),
                    title: Text(
                      AppStrings.t('aiClientSubscription'),
                      style: AppTextStyle.bodyLarge(c.textPrimary),
                    ),
                    subtitle: Text(
                      AppStrings.t('aiClientAccountLimits'),
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                    onTap: _connectAccount,
                  ),
                  Divider(indent: 50, height: 1, color: c.divider),
                  NavigationRow(
                    key: const ValueKey('ai-more-providers'),
                    enabled: !_busy,
                    leading: Icon(
                      HeroAppIcons.sliders.data,
                      color: c.action,
                      size: 23,
                    ),
                    title: Text(
                      AppStrings.t('aiClientMore'),
                      style: AppTextStyle.bodyLarge(c.textPrimary),
                    ),
                    onTap: () {
                      FocusScope.of(context).unfocus();
                      if (!_hidden) setState(() => _hidden = true);
                      widget.openProviders();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                AppStrings.t('aiClientLocal'),
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote(c.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
