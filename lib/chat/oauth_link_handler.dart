import 'dart:async';

import 'package:flutter/material.dart';
import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/account_store.dart';
import '../components/confirm_dialog.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

int _oauthGeneration = 0;

/// Invalidates any OAuth prompt that was started by an earlier link.
///
/// The dialog can still be visible until the user dismisses it, but every
/// subsequent TDLib mutation is guarded by this generation.
void invalidateTelegramOauthFlow() {
  _oauthGeneration++;
}

class _OauthSnapshot {
  const _OauthSnapshot({required this.info, required this.botName});

  final Map<String, dynamic> info;
  final String botName;
}

class _OauthDecision {
  const _OauthDecision({
    required this.allowWriteAccess,
    required this.allowPhoneNumberAccess,
  });

  final bool allowWriteAccess;
  final bool allowPhoneNumberAccess;
}

AccountSummary selectOauthDefaultAccount({
  required List<AccountSummary> accounts,
  required int activeSlot,
  required int hintedUserId,
}) {
  if (hintedUserId != 0) {
    for (final account in accounts) {
      if (account.userId == hintedUserId) return account;
    }
  }
  return accounts.firstWhere(
    (account) => account.slot == activeSlot,
    orElse: () => accounts.first,
  );
}

Map<String, dynamic> oauthInfoRequest(String url) => {
  '@type': 'getOauthLinkInfo',
  'url': url,
  'in_app_origin': '',
};

Map<String, dynamic> oauthMatchCodeRequest(String url, String matchCode) => {
  '@type': 'checkOauthRequestMatchCode',
  'url': url,
  'match_code': matchCode,
};

Map<String, dynamic> oauthAcceptRequest(
  String url, {
  required String matchCode,
  required bool allowWriteAccess,
  required bool allowPhoneNumberAccess,
}) => {
  '@type': 'acceptOauthRequest',
  'url': url,
  'match_code': matchCode,
  'allow_write_access': allowWriteAccess,
  'allow_phone_number_access': allowPhoneNumberAccess,
};

Map<String, dynamic> oauthDeclineRequest(String url) => {
  '@type': 'declineOauthRequest',
  'url': url,
};

/// Processes a Telegram OAuth deep link that entered Navo from the operating
/// system. Callers inside Navo must never route OAuth links here.
Future<void> openTelegramOauthLink(
  BuildContext context, {
  required String url,
}) async {
  if (url.trim().isEmpty) return;
  final generation = ++_oauthGeneration;
  final recoveryGeneration = TdClient.shared.recoveryGeneration;
  final accounts = context.read<AccountStore>();
  try {
    await accounts.refresh();
  } catch (_) {}
  if (!context.mounted ||
      generation != _oauthGeneration ||
      recoveryGeneration != TdClient.shared.recoveryGeneration) {
    return;
  }

  final available = accounts.summaries
      .where((account) => TdClient.shared.clientId(account.slot) != null)
      .toList(growable: false);
  if (available.isEmpty) {
    showToast(context, AppStringKeys.oauthAccountUnavailable);
    return;
  }

  var selected = selectOauthDefaultAccount(
    accounts: available,
    activeSlot: accounts.activeSlot,
    hintedUserId: 0,
  );
  var clientId = TdClient.shared.clientId(selected.slot)!;
  if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId)) {
    return;
  }
  var snapshot = await _loadOauthSnapshot(url, clientId);
  if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId) ||
      !context.mounted) {
    return;
  }

  final hintedUserId = snapshot.info.int64('user_id') ?? 0;
  final hintedAccount = selectOauthDefaultAccount(
    accounts: available,
    activeSlot: accounts.activeSlot,
    hintedUserId: hintedUserId,
  );
  if (hintedAccount.slot != selected.slot) {
    final hintedClientId = TdClient.shared.clientId(hintedAccount.slot);
    if (hintedClientId != null) {
      selected = hintedAccount;
      clientId = hintedClientId;
      if (!_isCurrent(
        generation,
        recoveryGeneration,
        selected.slot,
        clientId,
      )) {
        return;
      }
      snapshot = await _loadOauthSnapshot(url, clientId);
    }
  }
  if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId) ||
      !context.mounted) {
    return;
  }

  if (available.length > 1) {
    final choice = await _chooseAccount(context, available, selected);
    if (choice == null) {
      await _decline(
        url,
        clientId,
        generation,
        recoveryGeneration,
        selected.slot,
      );
      return;
    }
    selected = choice;
    final chosenClientId = TdClient.shared.clientId(selected.slot);
    if (chosenClientId == null) {
      if (context.mounted) {
        showToast(context, AppStringKeys.oauthAccountUnavailable);
      }
      return;
    }
    clientId = chosenClientId;
    if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId)) {
      return;
    }
    snapshot = await _loadOauthSnapshot(url, clientId);
  }
  if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId) ||
      !context.mounted) {
    return;
  }

  final matchCodes = snapshot.info.strs('match_codes');
  final matchFirst = snapshot.info.boolean('match_code_first') ?? false;
  var matchCode = '';
  if (matchFirst && matchCodes.isNotEmpty) {
    final selectedCode = await _chooseMatchCode(context, matchCodes);
    if (selectedCode == null) {
      await _decline(
        url,
        clientId,
        generation,
        recoveryGeneration,
        selected.slot,
      );
      return;
    }
    if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId)) {
      return;
    }
    await TdClient.shared.queryTo(
      oauthMatchCodeRequest(url, selectedCode),
      clientId,
    );
    matchCode = selectedCode;
  }
  if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId) ||
      !context.mounted) {
    return;
  }

  final decision = await _confirmAuthorization(
    context,
    account: selected,
    snapshot: snapshot,
  );
  if (decision == null) {
    await _decline(
      url,
      clientId,
      generation,
      recoveryGeneration,
      selected.slot,
    );
    return;
  }

  if (!matchFirst && matchCodes.isNotEmpty) {
    if (!context.mounted) return;
    final selectedCode = await _chooseMatchCode(context, matchCodes);
    if (selectedCode == null) {
      await _decline(
        url,
        clientId,
        generation,
        recoveryGeneration,
        selected.slot,
      );
      return;
    }
    matchCode = selectedCode;
  }
  if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId) ||
      !context.mounted) {
    return;
  }

  final accepted = await TdClient.shared.queryTo(
    oauthAcceptRequest(
      url,
      matchCode: matchCode,
      allowWriteAccess: decision.allowWriteAccess,
      allowPhoneNumberAccess: decision.allowPhoneNumberAccess,
    ),
    clientId,
  );
  if (!_isCurrent(generation, recoveryGeneration, selected.slot, clientId) ||
      !context.mounted) {
    return;
  }
  final redirect = accepted.str('url')?.trim() ?? '';
  if (redirect.isEmpty) {
    showToast(context, AppStringKeys.oauthSuccess);
    return;
  }
  final uri = Uri.tryParse(redirect);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    showToast(context, AppStringKeys.oauthInvalid);
    return;
  }
  try {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      showToast(context, AppStringKeys.oauthOpenBrowserFailed);
    }
  } catch (_) {
    if (context.mounted) {
      showToast(context, AppStringKeys.oauthOpenBrowserFailed);
    }
  }
}

Future<_OauthSnapshot> _loadOauthSnapshot(String url, int clientId) async {
  final info = await TdClient.shared.queryTo(oauthInfoRequest(url), clientId);
  var botName = '';
  final botUserId = info.int64('bot_user_id') ?? 0;
  if (botUserId != 0) {
    try {
      final bot = await TdClient.shared.queryTo({
        '@type': 'getUser',
        'user_id': botUserId,
      }, clientId);
      botName = TDParse.userName(bot);
    } catch (_) {}
  }
  return _OauthSnapshot(info: info, botName: botName);
}

bool _isCurrent(
  int generation,
  int recoveryGeneration,
  int slot,
  int clientId,
) =>
    generation == _oauthGeneration &&
    recoveryGeneration == TdClient.shared.recoveryGeneration &&
    TdClient.shared.clientId(slot) == clientId &&
    clientId != 0;

Future<void> _decline(
  String url,
  int clientId,
  int generation,
  int recoveryGeneration,
  int slot,
) async {
  if (!_isCurrent(generation, recoveryGeneration, slot, clientId)) return;
  try {
    await TdClient.shared.queryTo(oauthDeclineRequest(url), clientId);
  } catch (_) {}
}

Future<AccountSummary?> _chooseAccount(
  BuildContext context,
  List<AccountSummary> accounts,
  AccountSummary selected,
) {
  return showGlassDialog<AccountSummary>(
    context: context,
    title: AppStringKeys.oauthChooseAccount,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final account in accounts)
          ListTile(
            selected: account.slot == selected.slot,
            title: Text(account.name),
            subtitle: account.phone.isEmpty ? null : Text(account.phone),
            leading: PhotoAvatar(
              title: account.name,
              fallbackPath: account.avatarPath,
              size: 36,
            ),
            trailing: account.slot == selected.slot
                ? const Icon(NavoGlyph.circleCheck)
                : null,
            onTap: () => Navigator.of(context).pop(account),
          ),
      ],
    ),
    actions: (dialogContext) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(dialogContext).pop(),
      ),
    ],
  );
}

Future<String?> _chooseMatchCode(BuildContext context, List<String> codes) {
  return showGlassDialog<String>(
    context: context,
    title: AppStringKeys.oauthMatchCodeTitle,
    message: AppStringKeys.oauthMatchCodeBody,
    content: Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final code in codes)
          NavoGlassButton(
            onPressed: () => Navigator.of(context).pop(code),
            child: Text(code, style: const TextStyle(fontSize: 28)),
          ),
      ],
    ),
    actions: (dialogContext) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(dialogContext).pop(),
      ),
    ],
  );
}

Future<_OauthDecision?> _confirmAuthorization(
  BuildContext context, {
  required AccountSummary account,
  required _OauthSnapshot snapshot,
}) {
  var allowWrite = false;
  var allowPhone = false;
  final info = snapshot.info;
  final asksWrite = info.boolean('request_write_access') ?? false;
  final asksPhone = info.boolean('request_phone_number_access') ?? false;
  final detailRows = <(String, String)>[
    (AppStringKeys.oauthWebsite, info.str('domain') ?? ''),
    (AppStringKeys.oauthBot, snapshot.botName),
    (AppStringKeys.oauthBrowser, info.str('browser') ?? ''),
    (AppStringKeys.oauthPlatform, info.str('platform') ?? ''),
    (AppStringKeys.oauthIpAddress, info.str('ip_address') ?? ''),
    (AppStringKeys.oauthLocation, info.str('location') ?? ''),
  ];
  return showGlassDialog<_OauthDecision>(
    context: context,
    title: AppStringKeys.oauthTitle,
    content: StatefulBuilder(
      builder: (context, setState) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: PhotoAvatar(
              title: account.name,
              fallbackPath: account.avatarPath,
              size: 42,
            ),
            title: Text(account.name),
            subtitle: Text(account.phone),
          ),
          for (final row in detailRows)
            if (row.$2.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 104,
                      child: Text(
                        AppStrings.t(row.$1),
                        style: AppTextStyle.body(context.colors.textSecondary),
                      ),
                    ),
                    Expanded(child: Text(row.$2)),
                  ],
                ),
              ),
          if (asksWrite) ...[
            const SizedBox(height: 12),
            NavoGlassSwitchTile(
              contentPadding: EdgeInsets.zero,
              title: Text(AppStrings.t(AppStringKeys.oauthAllowMessages)),
              value: allowWrite,
              onChanged: (value) => setState(() => allowWrite = value),
            ),
          ],
          if (asksPhone)
            NavoGlassSwitchTile(
              contentPadding: EdgeInsets.zero,
              title: Text(AppStrings.t(AppStringKeys.oauthAllowPhone)),
              value: allowPhone,
              onChanged: (value) => setState(() => allowPhone = value),
            ),
        ],
      ),
    ),
    actions: (dialogContext) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(dialogContext).pop(),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.oauthAuthorize),
        emphasized: true,
        onTap: () => Navigator.of(dialogContext).pop(
          _OauthDecision(
            allowWriteAccess: asksWrite && allowWrite,
            allowPhoneNumberAccess: asksPhone && allowPhone,
          ),
        ),
      ),
    ],
  );
}

Future<void> showInAppOauthSafetyNotice(BuildContext context) async {
  await confirmDialog(
    context,
    title: AppStringKeys.oauthExternalOnlyTitle,
    message: AppStringKeys.oauthExternalOnlyBody,
    showCancel: false,
  );
}

String oauthErrorMessage(Object error) {
  if (error is TdError) {
    final message = error.message.toUpperCase();
    if (message.contains('URL_EXPIRED')) return AppStringKeys.oauthExpired;
    if (message.contains('OAUTH_REQUEST_INVALID') ||
        message.contains('URL_INVALID')) {
      return AppStringKeys.oauthInvalid;
    }
  }
  return AppStringKeys.oauthFailed;
}

Future<void> reportOauthError(BuildContext context, Object error) async {
  if (!context.mounted) return;
  showToast(context, oauthErrorMessage(error));
}
