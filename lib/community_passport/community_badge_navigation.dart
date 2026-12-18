import 'dart:async';
import 'package:flutter/material.dart';
import '../app/navo_router.dart';
import '../chat/link_handler.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/chat_membership.dart';
import '../tdlib/td_client.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

Future<void> openCommunityBadgeCommunity(
  BuildContext context,
  CommunityBadgeCampaign campaign,
) async {
  unawaited(
    CommunityPassportApi.recordEvent(campaign.publicToken, 'open_community'),
  );
  final slot = TdClient.shared.activeSlot;
  final client = TdClient.shared.requestClientId;
  final username = campaign.chatUsername.trim().replaceFirst('@', '');
  if (username.isNotEmpty) {
    await openLink(context, 'https://navo.social/$username');
    return;
  }
  if (campaign.hasJoinLink) {
    try {
      final joinLink = await CommunityPassportApi.communityJoinTarget(
        campaign.publicToken,
      );
      if (!context.mounted ||
          !TdClient.shared.isClientActiveForSlot(slot, client)) {
        return;
      }
      await joinChatInviteWithConfirmation(context, joinLink);
    } catch (error) {
      if (context.mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.communityPassportNetworkError),
        );
      }
    }
    return;
  }
  try {
    final membership = await verifyCurrentUserChatMembership(
      chatId: campaign.chatId,
    );
    if (!context.mounted ||
        !TdClient.shared.isClientActiveForSlot(slot, client)) {
      return;
    }
    if (membership == CurrentUserChatMembership.joined) {
      NavoRouter.openChatById(
        context,
        chatId: campaign.chatId,
        title: campaign.chatTitle,
      );
    } else {
      showToast(
        context,
        AppStrings.t(AppStringKeys.communityPassportMembershipRequired),
      );
    }
  } catch (error) {
    if (context.mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.communityPassportNetworkError),
      );
    }
  }
}
