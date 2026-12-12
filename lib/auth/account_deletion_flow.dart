import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../tdlib/td_client.dart';
import 'account_store.dart';
import 'auth_manager.dart';

/// Deletes an authorized account from Privacy & Security. Returns only after
/// the server request and any local account cleanup finish.
Future<void> requestTelegramAccountDeletion(
  BuildContext context, {
  required int slot,
  String? accountLabel,
}) async {
  final client = TdClient.shared;
  final clientId = client.clientId(slot);
  if (clientId == null) return;
  final accounts = context.read<AccountStore>();
  final auth = context.read<AuthManager>();
  final reasonController = TextEditingController();
  final passwordController = TextEditingController();
  ({String reason, String password})? details;
  try {
    details = await showGlassDialog<({String reason, String password})>(
      context: context,
      title: AppStringKeys.privacyDeleteTelegramAccount,
      message: AppStringKeys.privacyDeletePasswordMessage,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: reasonController,
            decoration: InputDecoration(
              labelText: AppStrings.t(AppStringKeys.privacyDeleteReason),
            ),
            maxLines: 2,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: passwordController,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: AppStrings.t(AppStringKeys.privacyDeletePassword),
            ),
          ),
        ],
      ),
      actions: (dialogContext) => [
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.countryPickerCancel),
          onTap: () => Navigator.of(dialogContext).pop(),
        ),
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.privacyDeleteContinue),
          onTap: () => Navigator.of(dialogContext).pop((
            reason: reasonController.text.trim(),
            password: passwordController.text,
          )),
        ),
      ],
    );
  } finally {
    reasonController.dispose();
    passwordController.dispose();
  }
  if (details == null || !context.mounted) return;

  final label = accountLabel?.trim() ?? '';
  final confirmed = await confirmDialog(
    context,
    title: AppStringKeys.privacyDeleteTelegramAccount,
    message: [
      if (label.isNotEmpty)
        AppStrings.t(AppStringKeys.privacyDeletingAccount, {'value1': label}),
      AppStrings.t(AppStringKeys.privacyDeleteTelegramAccountMessage),
      if (details.password.isEmpty)
        AppStrings.t(AppStringKeys.privacyDeleteNoPasswordDelay),
    ].join('\n\n'),
    confirmText: AppStringKeys.privacyDeleteTelegramAccountConfirm,
    destructive: true,
  );
  if (!confirmed ||
      !context.mounted ||
      !client.isClientActiveForSlot(slot, clientId)) {
    return;
  }

  try {
    await client.queryTo({
      '@type': 'deleteAccount',
      'reason': details.reason,
      'password': details.password,
    }, clientId);
  } catch (error) {
    if (!context.mounted) return;
    if (error is TdError &&
        error.code == 420 &&
        error.message.startsWith('2FA_CONFIRM_WAIT_')) {
      await confirmDialog(
        context,
        title: AppStringKeys.privacyDeletePendingTitle,
        message: AppStringKeys.privacyDeletePendingMessage,
        showCancel: false,
      );
    } else if (error is TdError && error.message == 'PASSWORD_HASH_INVALID') {
      showToast(context, AppStringKeys.privacyDeleteIncorrectPassword);
    } else {
      showToast(context, error is TdError ? error.message : error.toString());
    }
    return;
  }

  // The server request succeeded. A later local I/O failure must never be
  // reported as if Telegram rejected deletion.
  try {
    await accounts.removeDeletedAccount(slot, auth);
  } catch (_) {
    if (context.mounted) {
      await confirmDialog(
        context,
        title: AppStringKeys.privacyDeleteTelegramAccount,
        message: AppStringKeys.privacyDeleteLocalCleanupFailed,
        showCancel: false,
      );
    }
  }
}
