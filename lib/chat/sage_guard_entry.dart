import 'dart:async';

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../profile/bot_permission_sheet.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'link_handler.dart';

const sageGuardBotUsername = 'SageGuardBot';
const sageGuardBotHandle = 'navo.social/$sageGuardBotUsername';

enum SageGuardEntrySource { composer, management }

bool shouldShowSageGuardEntry({
  required bool isGroup,
  required bool isChatStaff,
}) => isGroup && isChatStaff;

Set<String> sageGuardRequiredRights({required bool isChannel}) => isChannel
    ? const {'can_post_messages', 'can_edit_messages', 'can_delete_messages'}
    : const {'can_delete_messages', 'can_restrict_members', 'can_invite_users'};

bool canPromoteSageGuard(Map<String, dynamic>? status) =>
    status?.type == 'chatMemberStatusCreator' ||
    (status?.type == 'chatMemberStatusAdministrator' &&
        (status?.obj('rights')?.boolean('can_promote_members') ?? false));

bool isSageGuardReady(Map<String, dynamic>? status, {required bool isChannel}) {
  if (status?.type != 'chatMemberStatusAdministrator') return false;
  final rights = status?.obj('rights');
  return sageGuardRequiredRights(
    isChannel: isChannel,
  ).every((right) => rights?.boolean(right) == true);
}

String sageGuardSettingsUrl(int chatId) =>
    'https://navo.social/$sageGuardBotUsername?start=settings_$chatId';

String sageGuardErrorMessage(Object error) {
  if (error is TimeoutException) return AppStringKeys.sageGuardNetworkFailed;
  if (error is TdError) {
    final message = error.message.toUpperCase();
    if (message.contains('USERNAME_NOT_OCCUPIED') ||
        message.contains('USER_NOT_FOUND')) {
      return AppStringKeys.sageGuardResolveFailed;
    }
    if (message.contains('USER_BANNED') ||
        message.contains('BANNED_IN_CHANNEL')) {
      return AppStringKeys.sageGuardBotBlocked;
    }
    if (error.code >= 500 ||
        message.contains('NETWORK') ||
        message.contains('REQUEST_ABORTED') ||
        message.contains('TIMEOUT')) {
      return AppStringKeys.sageGuardNetworkFailed;
    }
  }
  return AppStringKeys.sageGuardActionFailed;
}

int _sageGuardGeneration = 0;

class _SageGuardTransaction {
  const _SageGuardTransaction({
    required this.generation,
    required this.slot,
    required this.clientId,
    required this.recoveryGeneration,
    required this.chatId,
  });

  final int generation;
  final int slot;
  final int clientId;
  final int recoveryGeneration;
  final int chatId;

  bool get isCurrent =>
      generation == _sageGuardGeneration &&
      recoveryGeneration == TdClient.shared.recoveryGeneration &&
      TdClient.shared.activeSlot == slot &&
      TdClient.shared.clientId(slot) == clientId &&
      clientId != 0;
}

Future<void> openSageGuardForChat(
  BuildContext context, {
  required int chatId,
  required String title,
  required bool isChannel,
  required SageGuardEntrySource source,
}) async {
  final generation = ++_sageGuardGeneration;
  if (source == SageGuardEntrySource.composer) {
    final continueSetup = await _showSageGuardIntroduction(
      context,
      isChannel: isChannel,
    );
    if (continueSetup != true || !context.mounted) return;
  }

  final slot = TdClient.shared.activeSlot;
  final clientId = TdClient.shared.clientId(slot) ?? 0;
  final transaction = _SageGuardTransaction(
    generation: generation,
    slot: slot,
    clientId: clientId,
    recoveryGeneration: TdClient.shared.recoveryGeneration,
    chatId: chatId,
  );
  if (!transaction.isCurrent) {
    if (context.mounted) {
      showToast(context, AppStringKeys.sageGuardActionFailed);
    }
    return;
  }

  try {
    final currentChatRaw = await TdClient.shared.queryTo({
      '@type': 'getChat',
      'chat_id': chatId,
    }, clientId);
    if (!transaction.isCurrent || !context.mounted) return;
    final currentChat = TDParse.chat(currentChatRaw);
    if (currentChat == null ||
        (currentChat.kind != ChatKind.group &&
            currentChat.kind != ChatKind.channel)) {
      throw const _SageGuardFailure(AppStringKeys.sageGuardActionFailed);
    }
    if (currentChat.title.trim().isEmpty || currentChat.title == '—') {
      currentChat.title = title;
    }
    final currentIsChannel = currentChat.kind == ChatKind.channel;

    final me = await TdClient.shared.queryTo({'@type': 'getMe'}, clientId);
    final meId = me.int64('id') ?? 0;
    if (meId == 0 || !transaction.isCurrent) {
      throw const _SageGuardFailure(AppStringKeys.sageGuardActionFailed);
    }
    final selfMember = await TdClient.shared.queryTo({
      '@type': 'getChatMember',
      'chat_id': chatId,
      'member_id': {'@type': 'messageSenderUser', 'user_id': meId},
    }, clientId);
    if (!transaction.isCurrent || !context.mounted) return;
    final selfStatus = selfMember.obj('status');
    final isStaff =
        selfStatus?.type == 'chatMemberStatusCreator' ||
        selfStatus?.type == 'chatMemberStatusAdministrator';
    if (!isStaff) return;
    final canPromote = canPromoteSageGuard(selfStatus);

    final botChat = await TdClient.shared.queryTo({
      '@type': 'searchPublicChat',
      'username': sageGuardBotUsername,
    }, clientId);
    if (!transaction.isCurrent || !context.mounted) return;
    final botUserId = botChat.obj('type')?.int64('user_id') ?? 0;
    if (botUserId == 0) {
      throw const _SageGuardFailure(AppStringKeys.sageGuardResolveFailed);
    }

    Map<String, dynamic>? botStatus;
    try {
      final botMember = await TdClient.shared.queryTo({
        '@type': 'getChatMember',
        'chat_id': chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': botUserId},
      }, clientId);
      botStatus = botMember.obj('status');
    } catch (error) {
      // TDLib versions differ on whether a never-added member is returned as
      // left or as a not-participant error. Network and server failures must
      // still surface instead of being mistaken for a first-time install.
      final message = error is TdError ? error.message.toUpperCase() : '';
      if (!message.contains('USER_NOT_PARTICIPANT') &&
          !message.contains('CHAT_MEMBER_NOT_FOUND')) {
        rethrow;
      }
    }
    if (!transaction.isCurrent || !context.mounted) return;

    final requiredRights = sageGuardRequiredRights(isChannel: currentIsChannel);
    final botReady = isSageGuardReady(botStatus, isChannel: currentIsChannel);
    if (botReady) {
      await _openSageGuardSettings(context, transaction);
      return;
    }

    if (!canPromote) {
      await _showPromotionPermissionRequired(context, transaction);
      return;
    }

    if (botStatus?.type == 'chatMemberStatusBanned') {
      throw const _SageGuardFailure(AppStringKeys.sageGuardBotBlocked);
    }
    final added = await showBotPermissionSheet(
      context,
      botUserId: botUserId,
      botTitle: botChat.str('title') ?? sageGuardBotHandle,
      chat: currentChat,
      requestedRights: requiredRights,
      clientId: clientId,
      isCurrent: () => transaction.isCurrent,
    );
    if (added == true && transaction.isCurrent && context.mounted) {
      showToast(context, AppStringKeys.botPermAdded);
      await _openSageGuardSettings(context, transaction);
    }
  } on _SageGuardFailure catch (error) {
    if (transaction.isCurrent && context.mounted) {
      showToast(context, error.messageKey);
    }
  } catch (error) {
    if (transaction.isCurrent && context.mounted) {
      showToast(context, sageGuardErrorMessage(error));
    }
  }
}

Future<void> _openSageGuardSettings(
  BuildContext context,
  _SageGuardTransaction transaction,
) async {
  if (!transaction.isCurrent || !context.mounted) return;
  await openLink(context, sageGuardSettingsUrl(transaction.chatId));
}

Future<bool?> _showSageGuardIntroduction(
  BuildContext context, {
  required bool isChannel,
}) {
  return showGlassDialog<bool>(
    context: context,
    title: AppStringKeys.sageGuardTitle,
    content: _SageGuardDescription(isChannel: isChannel),
    actions: (dialogContext) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.botPermCancel),
        onTap: () => Navigator.of(dialogContext).pop(false),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.sageGuardCta),
        emphasized: true,
        onTap: () => Navigator.of(dialogContext).pop(true),
      ),
    ],
  );
}

Future<void> _showPromotionPermissionRequired(
  BuildContext context,
  _SageGuardTransaction transaction,
) async {
  final openBot = await showGlassDialog<bool>(
    context: context,
    title: AppStringKeys.sageGuardPermissionTitle,
    message: AppStringKeys.sageGuardPermissionBody,
    actions: (dialogContext) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.botPermCancel),
        onTap: () => Navigator.of(dialogContext).pop(false),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.sageGuardOpenBot),
        emphasized: true,
        onTap: () => Navigator.of(dialogContext).pop(true),
      ),
    ],
  );
  if (openBot == true && transaction.isCurrent && context.mounted) {
    await openLink(context, 'https://navo.social/$sageGuardBotUsername');
  }
}

class _SageGuardFailure implements Exception {
  const _SageGuardFailure(this.messageKey);

  final String messageKey;
}

class _SageGuardDescription extends StatelessWidget {
  const _SageGuardDescription({required this.isChannel});

  final bool isChannel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          sageGuardBotHandle,
          textAlign: TextAlign.center,
          style: AppTextStyle.bodyLarge(
            context.colors.action,
            weight: AppTextWeight.semibold,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          AppStrings.t(AppStringKeys.sageGuardBody),
          style: AppTextStyle.body(colors.textSecondary).copyWith(height: 1.35),
        ),
        const SizedBox(height: 14),
        const _SageGuardFeature(
          icon: HeroAppIcons.shieldHalved,
          label: AppStringKeys.sageGuardFeatureSpam,
        ),
        const SizedBox(height: 10),
        const _SageGuardFeature(
          icon: HeroAppIcons.circleCheck,
          label: AppStringKeys.sageGuardFeatureVerification,
        ),
        const SizedBox(height: 10),
        _SageGuardFeature(
          icon: HeroAppIcons.wandMagicSparkles,
          label: isChannel
              ? AppStringKeys.sageGuardFeatureChannelManagement
              : AppStringKeys.sageGuardFeatureManagement,
        ),
      ],
    );
  }
}

class _SageGuardFeature extends StatelessWidget {
  const _SageGuardFeature({required this.icon, required this.label});

  final AppIconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        AppIcon(icon, size: 19, color: context.colors.action),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            AppStrings.t(label),
            style: AppTextStyle.body(context.colors.textPrimary),
          ),
        ),
      ],
    );
  }
}

class SageGuardPromotionCard extends StatelessWidget {
  const SageGuardPromotionCard({
    super.key,
    required this.chatId,
    required this.title,
    required this.isChannel,
  });

  final int chatId;
  final String title;
  final bool isChannel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    void open() => unawaited(
      openSageGuardForChat(
        context,
        chatId: chatId,
        title: title,
        isChannel: isChannel,
        source: SageGuardEntrySource.management,
      ),
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppTheme.brand.withValues(alpha: 0.15),
            AppTheme.brand.withValues(alpha: 0.05),
          ],
        ),
        border: Border.all(
          color: context.colors.action.withValues(alpha: 0.24),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.action.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: AppIcon(
                  HeroAppIcons.shieldHalved,
                  size: 21,
                  color: context.colors.action,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            AppStrings.t(AppStringKeys.sageGuardTitle),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.bodyLarge(
                              colors.textPrimary,
                              weight: AppTextWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _SageGuardRecommendedBadge(),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sageGuardBotHandle,
                      style: AppTextStyle.footnote(
                        context.colors.action,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            AppStrings.t(AppStringKeys.sageGuardBody),
            style: AppTextStyle.footnote(
              colors.textSecondary,
            ).copyWith(height: 1.35),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: NavoGlassButton(
              prominent: true,
              onPressed: open,
              child: Text(
                AppStrings.t(AppStringKeys.sageGuardCta),
                style: const TextStyle(
                  fontSize: AppTextSize.body,
                  fontWeight: AppTextWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SageGuardRecommendedBadge extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: context.colors.action.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        AppStrings.t(AppStringKeys.sageGuardRecommended),
        style: AppTextStyle.tiny(
          context.colors.action,
          weight: AppTextWeight.semibold,
        ),
      ),
    );
  }
}
