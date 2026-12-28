import 'dart:async';
import 'package:Kelivo/features/provider/pages/oauth_provider_detail_page.dart';
import 'package:Kelivo/features/provider/widgets/oauth_login_panel.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/model_provider.dart';
import 'package:Kelivo/navo/access.dart';
import '../../components/confirm_dialog.dart' show showGlassSheet;
import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/page_layout.dart';
import '../../components/navo_glass_components.dart';
import '../../l10n/app_localizations.dart';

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
  CancelToken? _request;
  bool get _busy => _saving || _request != null;
  bool get _custom => _provider == 'Custom';
  String get _endpoint => _custom
      ? _url.text.trim().replaceFirst(RegExp(r'/+$'), '')
      : ProviderConfig.defaultsFor(_provider).baseUrl;

  @override
  void dispose() {
    _request?.cancel();
    _url.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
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
      setState(() => _error = 'aiClientEndpointHint');
      return null;
    }
    if ((!ClientAccess.isLoopback(uri) && credential.isEmpty) ||
        credential.contains(RegExp(r'[\r\n]')) ||
        requireModel && model.isEmpty) {
      setState(() => _error = 'aiClientCredentials');
      return null;
    }
    final id = _custom ? 'custom-${uri.host}' : _provider;
    final existing = widget.settings.providerConfigs;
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
    await showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            MediaQuery.viewInsetsOf(ctx).bottom + 20,
          ),
          child: OAuthLoginPanel(
            onViewDetails: (id) {
              if (owner?.valid == true)
                unawaited(showOAuthProviderDetails(ctx, id));
            },
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    final config = _config(requireModel: true);
    if (config == null) return;
    final settings = widget.settings;
    final owner = ClientAccess.active;
    setState(() {
      _saving = true;
      _error = null;
      _hidden = true;
    });
    FocusScope.of(context).unfocus();
    try {
      await settings.saveInitialModel(config);
    } catch (_) {
      if (mounted && owner?.valid != false)
        setState(() => _error = 'aiClientSavedFailed');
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
      setState(() => _error = 'aiClientResumeHint');
      return;
    }
    final token = CancelToken();
    setState(() {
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
              .where((v) => v.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      if (names.isEmpty) throw const FormatException();
      var query = '';
      final picked = await showGlassSheet<String>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (sheet) => StatefulBuilder(
          builder: (context, refresh) {
            final visible = query.isEmpty
                ? names
                : names.where((n) => n.toLowerCase().contains(query)).toList();
            return SafeArea(
              top: false,
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .64,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                      child: TextField(
                        autocorrect: false,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          hintText: AppStrings.t('aiClientModel'),
                          suffixText: '${visible.length}',
                        ),
                        onChanged: (value) =>
                            refresh(() => query = value.trim().toLowerCase()),
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: visible.length,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemBuilder: (_, i) => ListTile(
                          title: Text(visible[i]),
                          trailing: visible[i] == _model.text.trim()
                              ? const Icon(Icons.check_rounded)
                              : null,
                          onTap: () => Navigator.of(sheet).pop(visible[i]),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      if (mounted && owner.valid && picked != null) _model.text = picked;
    } catch (_) {
      if (mounted && owner.valid)
        setState(() {
          _error = owner.paused?.call() == true
              ? 'aiClientResumeHint'
              : 'aiClientFetchError';
        });
    } finally {
      if (!token.isCancelled) token.cancel();
      if (mounted) setState(() => _request = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final endpoint = _endpoint;
    final local = ClientAccess.isLoopback(Uri.tryParse(endpoint) ?? Uri());
    final field = InputDecorationTheme(
      filled: true,
      fillColor: colors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
          color: colors.outlineVariant.withValues(alpha: .48),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: colors.primary, width: 1.4),
      ),
      floatingLabelStyle: TextStyle(color: colors.primary),
    );
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        child: NavoPageContent(
          maxWidth: 490,
          child: Theme(
            data: theme.copyWith(inputDecorationTheme: field),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: CircleAvatar(
                    backgroundColor: colors.primaryContainer,
                    radius: 26,
                    child: Icon(
                      HeroAppIcons.wandMagicSparkles.data,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  AppStrings.t('aiClientConnect'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  AppStrings.t('aiClientCost'),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 14),
                NavoGlassButton(
                  key: const ValueKey('ai-connect-account'),
                  height: 48,
                  onPressed: _busy ? null : _connectAccount,
                  icon: const Icon(Icons.account_circle_outlined, size: 20),
                  label: AppStrings.t('aiClientSubscription'),
                ),
                const SizedBox(height: 18),
                DropdownButtonFormField<String>(
                  initialValue: _provider,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('aiClientProvider'),
                    helperText: _custom ? null : endpoint,
                    helperMaxLines: 2,
                  ),
                  items: [
                    for (final name in _presets.keys)
                      DropdownMenuItem(
                        value: name,
                        child: Text(
                          name == 'Custom'
                              ? AppStrings.t('aiClientCustom')
                              : name,
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) {
                          if (value == null || value == _provider) return;
                          setState(() {
                            _provider = value;
                            _key.clear();
                            _hidden = true;
                            _url.clear();
                            _model.text = _presets[value]!;
                            _error = null;
                          });
                        },
                ),
                const SizedBox(height: 14),
                if (_custom) ...[
                  TextField(
                    key: const ValueKey('ai-endpoint'),
                    controller: _url,
                    autocorrect: false,
                    enableSuggestions: false,
                    enabled: !_busy,
                    onChanged: (_) => setState(() {
                      _key.clear();
                      _error = null;
                    }),
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: AppStrings.t('aiClientAddress'),
                      hintText: 'https://example.com/v1',
                      helperText: AppStrings.t('aiClientEndpointHint'),
                      helperMaxLines: 2,
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                TextField(
                  key: const ValueKey('ai-key'),
                  controller: _key,
                  obscureText: _hidden,
                  enableIMEPersonalizedLearning: false,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  autocorrect: false,
                  enableSuggestions: false,
                  enabled: !_busy,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: AppStrings.t(
                      local ? 'aiClientOptionalKey' : 'aiClientKey',
                    ),
                    suffixIcon: IconButton(
                      tooltip: AppStrings.t(
                        _hidden ? 'showPassword' : 'hidePassword',
                      ),
                      onPressed: _busy
                          ? null
                          : () => setState(() => _hidden = !_hidden),
                      icon: Icon(
                        _hidden
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 20,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const ValueKey('ai-model'),
                  controller: _model,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  autocorrect: false,
                  enabled: !_busy,
                  onSubmitted: (_) => _save(),
                  decoration: InputDecoration(
                    labelText: AppStrings.t('aiClientModel'),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _fetch,
                    icon: _request != null
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator.adaptive(
                              strokeWidth: 2,
                            ),
                          )
                        : const Icon(Icons.list_alt_rounded, size: 18),
                    label: Text(AppStrings.t('aiClientFetch')),
                  ),
                ),
                if (_error == 'aiClientResumeHint')
                  TextButton.icon(
                    onPressed: () async {
                      await widget.openBudget();
                      if (mounted) setState(() => _error = null);
                    },
                    icon: const Icon(Icons.speed_rounded),
                    label: Text(AppStrings.t(_error!)),
                  )
                else if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      AppStrings.t(_error!),
                      style: TextStyle(color: colors.error),
                    ),
                  ),
                const SizedBox(height: 6),
                NavoGlassButton(
                  key: const ValueKey('ai-connect-start'),
                  prominent: true,
                  onPressed: _busy ? null : _save,
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        )
                      : Text(AppStrings.t('aiClientStart')),
                ),
                TextButton(
                  onPressed: _busy ? null : widget.openProviders,
                  child: Text(AppStrings.t('aiClientMore')),
                ),
                const SizedBox(height: 10),
                Text(
                  AppStrings.t('aiClientLocal'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
