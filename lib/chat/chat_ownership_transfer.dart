import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/navo_glass_dialog.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

Future<bool> confirmChatOwnershipTransfer(
  BuildContext context, {
  required TdClient client,
  required int slot,
  required int clientId,
  required int chatId,
  required int userId,
  required String userName,
  required bool isChannel,
}) async {
  final title = isChannel
      ? AppStringKeys.chatTransferChannel
      : AppStringKeys.chatTransferGroup;
  final confirmed = await confirmDialog(
    context,
    title: title,
    message: AppStrings.t(AppStringKeys.chatTransferConfirm, {
      'value1': userName,
    }),
    confirmText: AppStringKeys.chatTransferAction,
    destructive: true,
  );
  if (!context.mounted || !confirmed) return false;

  bool accountIsCurrent() => client.isClientActiveForSlot(slot, clientId);
  String? blocked;
  if (accountIsCurrent()) {
    try {
      final result = await client.queryTo({
        '@type': 'canTransferOwnership',
      }, clientId);
      blocked = _preflightMessage(result);
    } on TdError catch (error) {
      blocked = _transferError(error);
    } on TimeoutException {
      blocked = AppStrings.t(AppStringKeys.chatTransferCheckTimeout);
    } catch (_) {
      blocked = AppStrings.t(AppStringKeys.chatTransferCheckFailed);
    }
  }
  if (!context.mounted) return false;
  if (!accountIsCurrent()) {
    blocked = AppStrings.t(AppStringKeys.chatTransferAccountChanged);
  }
  if (blocked != null) {
    await confirmDialog(
      context,
      title: title,
      message: blocked,
      showCancel: false,
    );
    return false;
  }

  final transferred = await showNavoGlassDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TransferPasswordDialog(
      submit: (password) async {
        if (!accountIsCurrent()) {
          return AppStrings.t(AppStringKeys.chatTransferAccountChanged);
        }
        Map<String, dynamic> member;
        try {
          member = await client.queryTo({
            '@type': 'getChatMember',
            'chat_id': chatId,
            'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
          }, clientId);
        } on TdError {
          rethrow;
        } on TimeoutException {
          return AppStrings.t(AppStringKeys.chatTransferRecipientTimeout);
        } catch (_) {
          return AppStrings.t(AppStringKeys.chatTransferRecipientCheckFailed);
        }
        if (!accountIsCurrent()) {
          return AppStrings.t(AppStringKeys.chatTransferAccountChanged);
        }
        final status = member.obj('status')?.type;
        if (status == 'chatMemberStatusCreator') {
          return AppStrings.t(AppStringKeys.chatTransferRecipientAlreadyOwner);
        }
        if (status != 'chatMemberStatusAdministrator') {
          return AppStrings.t(AppStringKeys.chatTransferRecipientChanged);
        }
        final result = await client.queryTo({
          '@type': 'transferChatOwnership',
          'chat_id': chatId,
          'user_id': userId,
          'password': password,
        }, clientId);
        return result.type == 'ok'
            ? null
            : AppStrings.t(AppStringKeys.chatTransferFailed);
      },
    ),
  );
  return transferred == true;
}

String? _preflightMessage(Map<String, dynamic> result) => switch (result.type) {
  'canTransferOwnershipResultOk' => null,
  'canTransferOwnershipResultPasswordNeeded' => AppStrings.t(
    AppStringKeys.chatTransferPasswordNeeded,
  ),
  'canTransferOwnershipResultPasswordTooFresh' => _waitMessage(
    AppStringKeys.chatTransferPasswordFresh,
    result.integer('retry_after'),
  ),
  'canTransferOwnershipResultSessionTooFresh' => _waitMessage(
    AppStringKeys.chatTransferSessionFresh,
    result.integer('retry_after'),
  ),
  _ => AppStrings.t(AppStringKeys.chatTransferCheckFailed),
};

String _waitMessage(String key, int? seconds) {
  if (seconds == null || seconds <= 0) {
    return AppStrings.t(AppStringKeys.chatTransferTryLater);
  }
  return AppStrings.t(key, {'value1': ((seconds + 59) ~/ 60).toString()});
}

String _transferError(TdError error, {String? submittedPassword}) {
  final match = RegExp(
    r'^(PASSWORD_TOO_FRESH|SESSION_TOO_FRESH|FLOOD_WAIT)_(\d+)$',
  ).firstMatch(error.message);
  if (match != null) {
    final key = switch (match.group(1)) {
      'PASSWORD_TOO_FRESH' => AppStringKeys.chatTransferPasswordFresh,
      'SESSION_TOO_FRESH' => AppStringKeys.chatTransferSessionFresh,
      _ => AppStringKeys.chatTransferFloodWait,
    };
    return _waitMessage(key, int.tryParse(match.group(2)!));
  }
  final key = switch (error.message) {
    'PASSWORD_HASH_INVALID' => AppStringKeys.chatTransferPasswordInvalid,
    'PASSWORD_MISSING' => AppStringKeys.chatTransferPasswordNeeded,
    'PASSWORD_TOO_FRESH' ||
    'SESSION_TOO_FRESH' ||
    'FLOOD_WAIT' => AppStringKeys.chatTransferTryLater,
    'USER_NOT_MUTUAL_CONTACT' => AppStringKeys.chatTransferMutualContact,
    'USER_PRIVACY_RESTRICTED' => AppStringKeys.chatTransferRecipientPrivacy,
    'USER_CHANNELS_TOO_MUCH' => AppStringKeys.chatTransferRecipientLimit,
    'CHANNELS_ADMIN_PUBLIC_TOO_MUCH' => AppStringKeys.chatTransferPublicLimit,
    'USERS_TOO_MUCH' => AppStringKeys.chatTransferMemberLimit,
    'CHAT_ADMIN_REQUIRED' ||
    'CHAT_CREATOR_REQUIRED' ||
    'CHAT_WRITE_FORBIDDEN' => AppStringKeys.chatTransferOwnerRequired,
    'CHAT_MEMBER_ADD_FAILED' => AppStringKeys.chatTransferRecipientAddFailed,
    'USER_NOT_PARTICIPANT' => AppStringKeys.chatTransferRecipientChanged,
    'USER_ID_INVALID' ||
    'INPUT_USER_DEACTIVATED' ||
    'User not found' ||
    'User is deleted' ||
    'User is a bot' => AppStringKeys.chatTransferRecipientInvalid,
    'CHANNEL_INVALID' ||
    'CHANNEL_PRIVATE' ||
    'CHAT_ID_INVALID' ||
    'Chat not found' ||
    'Chat info not found' ||
    "Can't transfer chat ownership" =>
      AppStringKeys.chatTransferChatUnavailable,
    'CHANNEL_MONOFORUM_UNSUPPORTED' => AppStringKeys.chatTransferUnsupported,
    'SRP_ID_INVALID' => AppStringKeys.chatTransferVerificationExpired,
    'CHAT_NOT_MODIFIED' => AppStringKeys.chatTransferUnchanged,
    _ => null,
  };
  if (key != null) return AppStrings.t(key);
  // Surface protocol identifiers only. Arbitrary diagnostics can contain
  // request data, including the two-step password.
  final reason = error.message;
  final safeCode =
      (submittedPassword == null ||
          !reason.contains(submittedPassword.trim())) &&
      RegExp(r'^[A-Z][A-Z0-9_]{2,63}$').hasMatch(reason) &&
      reason.contains('_');
  return AppStrings.t(AppStringKeys.chatTransferTelegramError, {
    'value1': safeCode ? '${error.code} ($reason)' : '${error.code}',
  });
}

class _TransferPasswordDialog extends StatefulWidget {
  const _TransferPasswordDialog({required this.submit});

  final Future<String?> Function(String password) submit;

  @override
  State<_TransferPasswordDialog> createState() =>
      _TransferPasswordDialogState();
}

class _TransferPasswordDialogState extends State<_TransferPasswordDialog> {
  final _controller = TextEditingController();
  bool _submitting = false;
  bool _canRetry = true;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || !_canRetry || _controller.text.isEmpty) return;
    final password = _controller.text;
    _controller.clear();
    setState(() {
      _submitting = true;
      _error = null;
    });
    String? error;
    var canRetry = false;
    try {
      error = await widget.submit(password);
    } on TdError catch (failure) {
      error = _transferError(failure, submittedPassword: password);
      canRetry =
          failure.message == 'PASSWORD_HASH_INVALID' ||
          failure.message == 'SRP_ID_INVALID';
    } on TimeoutException {
      error = AppStrings.t(AppStringKeys.chatTransferSubmitTimeout);
    } catch (_) {
      error = AppStrings.t(AppStringKeys.chatTransferFailed);
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _error = error;
      _submitting = false;
      _canRetry = canRetry;
    });
  }

  @override
  Widget build(BuildContext context) => NavoGlassDialog(
    title: Text(AppStrings.t(AppStringKeys.chatTransferVerification)),
    content: TextField(
      controller: _controller,
      enabled: _canRetry,
      readOnly: _submitting,
      autofocus: true,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: AppStrings.t(AppStringKeys.twoStepCurrentPassword),
        errorText: _error,
        errorMaxLines: 5,
      ),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      NavoGlassButton(
        onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) => NavoGlassButton(
          prominent: true,
          onPressed: _submitting || !_canRetry || value.text.isEmpty
              ? null
              : _submit,
          child: _submitting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(AppStrings.t(AppStringKeys.chatTransferAction)),
        ),
      ),
    ],
  );
}
