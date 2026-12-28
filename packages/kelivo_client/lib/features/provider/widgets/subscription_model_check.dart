import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/providers/assistant_provider.dart';
import '../../../core/providers/settings_provider.dart';
import '../../home/utils/model_display_helper.dart';
import '../../model/widgets/model_select_sheet.dart';
import '../../../core/services/api/chat_api_service.dart';
import '../../../core/services/auth/provider_oauth_service.dart';
import '../../../core/services/auth/subscription_probe.dart';
import '../../../core/services/model_spec/model_spec_resolver.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../utils/oauth_failure_summary.dart';

class SubscriptionModelCheck extends StatefulWidget {
  const SubscriptionModelCheck({
    super.key,
    required this.config,
    required this.refreshUsage,
    this.probe = checkSubscriptionModel,
  });
  final ProviderConfig config;
  final Future<void> Function() refreshUsage;
  final Future<void> Function(ProviderConfig, String, String) probe;

  @override
  State<SubscriptionModelCheck> createState() => _SubscriptionModelCheckState();
}

class _SubscriptionModelCheckState extends State<SubscriptionModelCheck> {
  String? _model;
  String? _request;
  String? _verified;
  Object? _failure;

  void _stop() {
    final id = _request;
    _request = null;
    if (id != null) ChatApiService.cancelRequest(id);
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  void didUpdateWidget(SubscriptionModelCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    final c = widget.config;
    if (c.id != oldWidget.config.id ||
        c.oauthCredentials?.sessionId !=
            oldWidget.config.oauthCredentials?.sessionId ||
        !c.enabled ||
        c.oauthCredentials?.requiresLogin != false ||
        (_model != null && !c.isModelEnabled(_model!))) {
      _stop();
      _failure = _verified = _model = null;
    }
  }

  Future<void> _test(String model) async {
    if (_request != null) return;
    final id = const Uuid().v4();
    setState(() {
      _request = id;
      _model = model;
      _failure = _verified = null;
    });
    Object? failure;
    try {
      await widget.probe(widget.config, model, id);
    } catch (error) {
      failure = error;
    }
    if (!mounted || _request != id) return;
    setState(() {
      _request = null;
      _verified = failure == null ? model : null;
      _failure = failure;
    });
    if (failure == null ||
        failure is ProviderOAuthException &&
            failure.kind == ProviderOAuthFailure.quotaExceeded) {
      unawaited(widget.refreshUsage());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    if (!c.enabled || c.oauthCredentials?.requiresLogin != false) {
      return const SizedBox.shrink();
    }
    final models = c.enabledModels.where((id) {
      final spec = ModelSpecResolver.instance.spec(c, id);
      return !spec.isEmbedding && !spec.type.isMedia;
    }).toSet();
    if (models.isEmpty) return const SizedBox.shrink();
    final settings = context.watch<SettingsProvider>();
    final selected = settings.currentModelProvider == c.id
        ? settings.currentModelId
        : null;
    final model = models.contains(_model)
        ? _model!
        : models.contains(selected)
        ? selected!
        : models.first;
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final busy = _request != null;
    final verified = _verified == model;
    final failure = _failure;
    final controller = activeModelController[settings];
    final note = switch (Localizations.localeOf(context).languageCode) {
      'zh' =>
        Localizations.localeOf(context).scriptCode == 'Hant'
            ? '測試會傳送一則簡短訊息，可能消耗訂閱額度。'
            : '测试会发送一条简短消息，可能消耗订阅额度。',
      'de' =>
        'Der Test sendet eine kurze Nachricht und kann Kontingent verbrauchen.',
      'fr' => 'Le test envoie un court message et peut utiliser votre quota.',
      'es' => 'La prueba envía un mensaje breve y puede consumir cuota.',
      'ja' => 'テストで短いメッセージを送信し、利用枠を消費する場合があります。',
      'ko' => '테스트는 짧은 메시지를 보내며 구독 한도를 사용할 수 있습니다.',
      _ => 'Testing sends a short message and may use your plan allowance.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        DropdownButton<String>(
          key: const ValueKey('subscription-model'),
          isExpanded: true,
          value: model,
          items: [
            for (final id in models)
              DropdownMenuItem(
                value: id,
                child: Text(id, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: busy
              ? null
              : (id) => setState(() {
                  _model = id;
                  _failure = _verified = null;
                }),
        ),
        Text(
          note,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            IosTileButton(
              key: const ValueKey('subscription-test'),
              label: busy ? l.homePageCancel : l.providerDetailTestModel,
              icon: busy ? LucideIcons.x : LucideIcons.play,
              backgroundColor: cs.primary,
              onTap: () => busy ? setState(_stop) : unawaited(_test(model)),
            ),
            IosTileButton(
              key: const ValueKey('subscription-default'),
              icon: model == selected ? LucideIcons.check : LucideIcons.star,
              label: l.settingsPageDefaultModel,
              enabled: !busy && model != selected,
              onTap: () => unawaited(settings.setCurrentModel(c.id, model)),
            ),
          ],
        ),
        if (controller != null)
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final conversation = controller.currentConversation;
              final assistant = context
                  .watch<AssistantProvider?>()
                  ?.resolveConversationAssistant(conversation?.assistantId);
              final perChat = settings.perChatModelEnabled;
              if (perChat ? conversation == null : assistant == null) {
                return const SizedBox.shrink();
              }
              final actual = resolveChatModel(
                settings,
                conversation: conversation,
                assistant: assistant,
              );
              if (actual.modelId == null || actual.providerKey == null) {
                return const SizedBox.shrink();
              }
              final current = settings.providerConfigs[actual.providerKey];
              final same =
                  c.id == actual.providerKey && model == actual.modelId;
              final scope = perChat
                  ? l.toolPermissionScopeThisChat
                  : assistant!.name;
              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${l.defaultModelPageChatModelTitle} · ${current?.name ?? actual.providerKey} / ${actual.modelId}',
                      key: const ValueKey('subscription-current'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (!same) ...[
                      const SizedBox(height: 6),
                      IosTileButton(
                        key: const ValueKey('subscription-switch'),
                        icon: LucideIcons.arrowRight,
                        label: '${l.hotkeySwitchModel} · $scope',
                        enabled:
                            !busy && !controller.isCurrentConversationLoading,
                        onTap: () async {
                          if (!identical(
                                activeModelController[settings],
                                controller,
                              ) ||
                              controller.currentConversation?.id !=
                                  conversation?.id ||
                              settings.perChatModelEnabled != perChat ||
                              controller.isCurrentConversationLoading)
                            return;
                          final latest = settings.providerConfigs[c.id];
                          if (latest == null ||
                              !latest.enabled ||
                              !latest.isModelEnabled(model) ||
                              latest.oauthCredentials?.sessionId !=
                                  c.oauthCredentials?.sessionId)
                            return;
                          await applyChatModelSelection(
                            context,
                            controller,
                            ModelSelection(c.id, model),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        if (busy || verified || failure != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              busy
                  ? l.providerDetailPageTestingMessage
                  : verified
                  ? l.providerDetailPageTestSuccessMessage
                  : failure is ProviderOAuthException
                  ? '${oauthFailureSummary(l, failure)}${failure.statusCode == null ? '' : ' (HTTP ${failure.statusCode})'}'
                  : l.providerDetailTestFailed,
              key: const ValueKey('subscription-result'),
              style: TextStyle(color: failure != null ? cs.error : cs.primary),
            ),
          ),
      ],
    );
  }
}
