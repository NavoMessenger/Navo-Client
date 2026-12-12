import 'package:flutter/material.dart';

import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'link_handler.dart';

/// Handles Telegram's login-url button authorization handshake.
///
/// A login URL must not be opened directly: TDLib signs it for the current
/// account and may require explicit permission for the bot to write messages.
/// If an older server cannot resolve the metadata, the documented fallback is
/// to open the button's ordinary URL.
Future<void> openLoginUrlButton(
  BuildContext context, {
  required int chatId,
  required int messageId,
  required int? buttonId,
  required String fallbackUrl,
  required String buttonText,
}) async {
  if (buttonId == null || buttonId <= 0) {
    await openLink(context, fallbackUrl);
    return;
  }
  final client = TdClient.shared;
  try {
    final info = await client.query({
      '@type': 'getLoginUrlInfo',
      'chat_id': chatId,
      'message_id': messageId,
      'button_id': buttonId,
    });
    final type = info.type;
    var allowWriteAccess = false;
    if (type == 'loginUrlInfoRequestConfirmation') {
      final domain = info.str('domain') ?? '';
      final requestWriteAccess = info.boolean('request_write_access') ?? false;
      if (!context.mounted) return;
      final confirmed = await showGlassDialog<bool>(
        context: context,
        title: buttonText,
        content: Text(
          requestWriteAccess && domain.isNotEmpty
              ? '$domain\n\n${AppStrings.t(AppStringKeys.loginTermsBody)}'
              : (domain.isEmpty ? fallbackUrl : domain),
        ),
        actions: (ctx) => [
          glassDialogAction(
            label: AppStrings.t(AppStringKeys.countryPickerCancel),
            onTap: () => Navigator.of(ctx).pop(false),
          ),
          glassDialogAction(
            label: AppStrings.t(AppStringKeys.loginTermsAccept),
            emphasized: true,
            onTap: () => Navigator.of(ctx).pop(true),
          ),
        ],
      );
      if (confirmed != true) return;
      allowWriteAccess = requestWriteAccess;
    } else if (type != 'loginUrlInfoOpen') {
      if (!context.mounted) return;
      await openLink(context, fallbackUrl);
      return;
    }

    final result = await client.query({
      '@type': 'getLoginUrl',
      'chat_id': chatId,
      'message_id': messageId,
      'button_id': buttonId,
      'allow_write_access': allowWriteAccess,
    });
    final url = result.str('url');
    if (url == null || url.isEmpty) {
      if (!context.mounted) return;
      await openLink(context, fallbackUrl);
      return;
    }
    if (!context.mounted) return;
    await openLink(context, url);
  } catch (_) {
    // TDLib explicitly allows treating a login button as an ordinary URL when
    // authorization metadata cannot be resolved.
    if (fallbackUrl.isNotEmpty && context.mounted) {
      await openLink(context, fallbackUrl);
    } else if (context.mounted) {
      showToast(context, AppStringKeys.chatButtonUnsupported);
    }
  }
}
