import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:provider/provider.dart';
import 'oauth_account_card.dart';
import 'subscription_model_check.dart';

import '../../../core/providers/settings_provider.dart';
import '../../../core/services/auth/provider_oauth_service.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../shared/widgets/section_card.dart';
import '../../../shared/widgets/ios_form_text_field.dart';
import '../../../theme/app_font_weights.dart';
import '../../../theme/app_semantic_colors.dart';
import 'provider_avatar.dart';
import '../utils/oauth_failure_summary.dart';

String oauthErrorText(BuildContext context, Object error) {
  final l = AppLocalizations.of(context)!;
  if (error is! ProviderOAuthException) return l.oauthNetworkError;
  final summary = oauthFailureSummary(l, error);
  final status = [
    if (error.statusCode != null) 'HTTP ${error.statusCode}',
    if (error.transportFailure != null) error.transportFailure!.name,
    if (error.code?.isNotEmpty == true) error.code!,
  ].join(' / ');
  final stage = switch (error.stage) {
    ProviderOAuthStage.requestDeviceCode => l.oauthStageRequestDeviceCode,
    ProviderOAuthStage.waitDeviceAuthorization =>
      l.oauthStageWaitDeviceAuthorization,
    ProviderOAuthStage.prepareBrowser => l.oauthStagePrepareBrowser,
    ProviderOAuthStage.browserAuthorization => l.oauthStageBrowserAuthorization,
    ProviderOAuthStage.exchangeToken => l.oauthStageExchangeToken,
    ProviderOAuthStage.refreshToken => l.oauthStageRefreshToken,
    null => null,
  };
  return [
    if (stage != null) l.oauthFailureStage(stage),
    '$summary${status.isEmpty ? '' : ' ($status)'}',
    if (error.message?.isNotEmpty == true) error.message!,
  ].join('\n');
}

class OAuthLoginPanel extends StatefulWidget {
  const OAuthLoginPanel({
    super.key,
    this.provider,
    this.providerId,
    this.onConnected,
    this.onViewDetails,
    this.autoStart = false,
    this.service,
  });
  final bool autoStart;
  final ProviderOAuthService? service;
  final OAuthProvider? provider;
  final String? providerId;
  final ValueChanged<ProviderConfig>? onConnected;
  final ValueChanged<String>? onViewDetails;

  @override
  State<OAuthLoginPanel> createState() => _OAuthLoginPanelState();
}

class _OAuthLoginPanelState extends State<OAuthLoginPanel> {
  ProviderOAuthService get _service =>
      widget.service ?? ProviderOAuthService.instance;
  OAuthCancellation? _cancellation;
  OAuthProvider? _active;
  OAuthLoginPrompt? _prompt;
  ProviderConfig? _connected;
  Object? _error;
  bool _syncing = false;
  bool _loadingUsage = false;
  bool _showUsage = false;
  Object? _usageError;
  final _authorizationCode = TextEditingController();
  bool _invalidAuthorizationCode = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart && widget.provider != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_login(widget.provider!));
      });
    }
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    _authorizationCode.dispose();
    super.dispose();
  }

  Future<void> _login(OAuthProvider provider, {bool? deviceCode}) async {
    if (_active != null) return;
    final cancellation = OAuthCancellation();
    final useDeviceCode =
        deviceCode ??
        (provider != OAuthProvider.chatgpt && provider != OAuthProvider.claude);
    _authorizationCode.clear();
    setState(() {
      _active = provider;
      _error = null;
      _prompt = null;
      _invalidAuthorizationCode = false;
      _cancellation = cancellation;
    });
    try {
      final connected = await _service.login(
        provider: provider,
        providerId: widget.providerId,
        cancellation: cancellation,
        deviceCode: useDeviceCode,
        onPrompt: (value) {
          if (mounted && identical(cancellation, _cancellation)) {
            setState(() => _prompt = value);
          }
        },
      );
      if (!mounted || cancellation.isCancelled) return;
      setState(() {
        _connected = connected;
        _showUsage = false;
        _usageError = null;
        _loadingUsage = _syncing = false;
      });
      widget.onConnected?.call(connected);
      unawaited(_sync(connected));
      unawaited(_refreshUsage(connected));
    } catch (error) {
      if (mounted &&
          !cancellation.isCancelled &&
          !(error is ProviderOAuthException &&
              error.kind == ProviderOAuthFailure.cancelled)) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && identical(cancellation, _cancellation)) {
        setState(() {
          _authorizationCode.clear();
          _prompt = null;
          _active = null;
          _cancellation = null;
        });
      }
    }
  }

  void _cancel() {
    _cancellation?.cancel();
    _authorizationCode.clear();
    setState(() {
      _cancellation = null;
      _prompt = null;
      _active = null;
    });
  }

  Future<void> _sync(ProviderConfig config) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      await _service.syncModels(config.id);
    } catch (error) {
      if (mounted && identical(_connected, config)) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && identical(_connected, config)) {
        setState(() => _syncing = false);
      }
    }
  }

  Future<void> _refreshUsage(ProviderConfig config) async {
    if (_loadingUsage || !identical(_connected, config)) return;
    setState(() {
      _loadingUsage = true;
      _usageError = null;
    });
    try {
      await _service.fetchUsage(config);
    } catch (error) {
      if (mounted && identical(_connected, config)) {
        setState(() => _usageError = error);
      }
    } finally {
      if (mounted && identical(_connected, config)) {
        setState(() => _loadingUsage = false);
      }
    }
  }

  Widget _subscription(BuildContext context, ProviderConfig connected) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final config = context
        .watch<SettingsProvider>()
        .providerConfigs[connected.id];
    if (config == null ||
        config.oauthCredentials == null ||
        config.oauthCredentials?.sessionId !=
            connected.oauthCredentials?.sessionId) {
      return Text(l.oauthNotConnected);
    }
    final credentials = config.oauthCredentials!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OAuthAccountCard(
          avatar: ProviderAvatar(
            providerKey: config.id,
            displayName: config.name,
            size: 42,
          ),
          name: config.name,
          email: credentials.email,
          plan: credentials.plan,
          expired: credentials.requiresLogin,
          usage: _service.cachedUsage(config),
          loadingUsage: _loadingUsage,
          usageError: _usageError == null ? null : l.oauthUsageUnavailable,
          onRefresh: () => unawaited(_refreshUsage(connected)),
          showDetails: _showUsage,
          onDetails: () => setState(() => _showUsage = !_showUsage),
        ),
        if (_syncing) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          Text(l.oauthSyncing, textAlign: TextAlign.center),
        ] else if (_error != null || config.models.isEmpty) ...[
          const SizedBox(height: 12),
          Text(
            _error == null ||
                    _error is ProviderOAuthException &&
                        (_error as ProviderOAuthException).kind ==
                            ProviderOAuthFailure.invalidResponse
                ? l.oauthNoModels
                : oauthErrorText(context, _error!),
            style: TextStyle(color: cs.error),
          ),
          IosTileButton(
            key: const ValueKey('subscription-resync'),
            label: l.oauthSyncModels,
            icon: LucideIcons.refreshCw,
            onTap: () => unawaited(_sync(connected)),
          ),
        ],
        SubscriptionModelCheck(
          config: config,
          refreshUsage: () => _refreshUsage(connected),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    if (_active case final active?) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 8),
        child: Column(
          children: [
            ProviderAvatar(
              providerKey: active.displayName,
              displayName: active.displayName,
              size: 48,
            ),
            const SizedBox(height: 20),
            Text(
              l.oauthWaiting(active.displayName),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: AppFontWeights.semibold,
              ),
            ),
            const SizedBox(height: 20),
            if (_prompt?.userCode case final code?) ...[
              Text(
                l.oauthCodeHint,
                style: TextStyle(
                  fontSize: 13,
                  color: cs.onSurface.withValues(alpha: .6),
                ),
              ),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: SelectableText(
                  code,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: AppFontWeights.semibold,
                    letterSpacing: 3,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              IosTileButton(
                label: l.oauthCopyCode,
                icon: LucideIcons.copy,
                onTap: () => Clipboard.setData(ClipboardData(text: code)),
              ),
              const SizedBox(height: 12),
            ],
            if (_prompt != null &&
                (_prompt!.submitAuthorizationCode != null ||
                    !_prompt!.browserAuthorization ||
                    !(Platform.isAndroid || Platform.isIOS)))
              IosTileButton(
                label: l.oauthOpenBrowser,
                icon: LucideIcons.externalLink,
                onTap: () => launchUrl(
                  _prompt!.url,
                  mode: LaunchMode.externalApplication,
                ),
              ),
            const SizedBox(height: 12),
            if (_prompt?.submitAuthorizationCode case final submit?) ...[
              Text(
                l.oauthAuthorizationCodeHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurface.withValues(alpha: .6),
                ),
              ),
              const SizedBox(height: 12),
              IosFormTextField(
                label: l.oauthAuthorizationCode,
                controller: _authorizationCode,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) {
                  if (_invalidAuthorizationCode) {
                    setState(() => _invalidAuthorizationCode = false);
                  }
                },
              ),
              if (_invalidAuthorizationCode)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    l.oauthInvalidAuthorizationCode,
                    style: TextStyle(color: cs.error, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 12),
              IosTileButton(
                label: l.oauthSubmitAuthorizationCode,
                icon: LucideIcons.check,
                onTap: () => setState(
                  () => _invalidAuthorizationCode = !submit(
                    _authorizationCode.text,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            IosTileButton(
              key: const ValueKey('account-cancel'),
              label: l.oauthCancel,
              icon: LucideIcons.x,
              foregroundColor: cs.error,
              onTap: _cancel,
            ),
          ],
        ),
      );
    }
    if (_connected case final connected?) {
      final subscription =
          connected.oauthProvider == OAuthProvider.kimi ||
          connected.oauthProvider == OAuthProvider.claude;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            if (subscription)
              _subscription(context, connected)
            else ...[
              ProviderAvatar(
                providerKey: connected.id,
                displayName: connected.name,
                size: 48,
              ),
              const SizedBox(height: 16),
              Text(
                l.oauthConnected,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: AppFontWeights.semibold,
                  color: context.appColors.success,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                connected.oauthCredentials?.email ?? connected.name,
                textAlign: TextAlign.center,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    oauthErrorText(context, _error!),
                    style: TextStyle(color: cs.error),
                  ),
                ),
            ],
            const SizedBox(height: 16),
            if (widget.onViewDetails != null)
              IosTileButton(
                label: l.oauthDetails,
                icon: LucideIcons.arrowRight,
                backgroundColor: cs.primary,
                onTap: () => widget.onViewDetails!(connected.id),
              ),
            if (widget.provider == null) ...[
              const SizedBox(height: 12),
              IosTileButton(
                label: l.oauthConnectAnother,
                icon: LucideIcons.plus,
                onTap: () => setState(() {
                  _connected = null;
                  _error = null;
                }),
              ),
            ],
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          dividers: true,
          children: [
            for (final provider
                in widget.provider == null
                    ? OAuthProvider.values.where((p) => p.clientId.isNotEmpty)
                    : [widget.provider!])
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final heading = Row(
                      children: [
                        ProviderAvatar(
                          providerKey: provider.displayName,
                          displayName: provider.displayName,
                          size: 34,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                provider.displayName,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: AppFontWeights.semibold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                switch (provider) {
                                  OAuthProvider.chatgpt => 'Codex',
                                  OAuthProvider.grok => 'xAI · Grok Build',
                                  OAuthProvider.kimi => 'Kimi Code',
                                  OAuthProvider.claude => 'Claude Code',
                                },
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurface.withValues(alpha: .6),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                    final action = IosTileButton(
                      key: ValueKey('account-${provider.name}'),
                      label: widget.providerId == null
                          ? l.oauthLogin
                          : l.oauthRelogin,
                      icon: LucideIcons.logIn,
                      backgroundColor: cs.primary,
                      onTap: () => _login(provider),
                    );
                    if (MediaQuery.textScalerOf(context).scale(14) > 18 ||
                        box.maxWidth < 225) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [heading, const SizedBox(height: 10), action],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: heading),
                        const SizedBox(width: 6),
                        action,
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
        if (kelivoPersonalLogin && widget.provider == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Text(
              _personalLoginNotice(Localizations.localeOf(context)),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          Text(
            oauthErrorText(context, _error!),
            style: TextStyle(color: cs.error),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

String _personalLoginNotice(Locale locale) => switch (locale.languageCode) {
  'zh' =>
    locale.scriptCode == 'Hant'
        ? 'Kimi Code 和 Claude 為實驗性登入。授權頁可能顯示官方工具名稱，實際由 Navo 連線。服務商可能限制帳號或拒絕使用訂閱額度。'
        : 'Kimi Code 和 Claude 为实验性登录。授权页可能显示官方工具名称，实际由 Navo 连接。服务商可能限制账号或拒绝使用订阅额度。',
  'ja' =>
    'Kimi Code と Claude は試験対応です。認証画面に公式ツール名が表示されても、接続元は Navo です。提供元がアカウントやプランの利用を制限する場合があります。',
  'ko' =>
    'Kimi Code와 Claude 로그인은 실험 기능입니다. 공식 도구 이름이 표시되어도 Navo에서 연결합니다. 제공업체가 계정이나 구독 사용을 제한할 수 있습니다.',
  'fr' =>
    'Connexion expérimentale à Kimi Code et Claude via Navo, même si un outil officiel est affiché. Le fournisseur peut limiter le compte ou l’abonnement.',
  'es' =>
    'Acceso experimental a Kimi Code y Claude desde Navo aunque aparezca la herramienta oficial. El proveedor puede limitar la cuenta o la suscripción.',
  'de' =>
    'Experimentelle Anmeldung bei Kimi Code und Claude über Navo, auch wenn das offizielle Tool angezeigt wird. Der Anbieter kann Konto oder Abo einschränken.',
  _ =>
    'Experimental Kimi Code and Claude sign-in connects Navo even if the page names an official tool. Providers may restrict accounts or decline plan access.',
};
