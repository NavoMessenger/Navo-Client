//
//  privacy_security_view.dart
//
//  隐私与安全 — privacy rows aligned with official Telegram (12 settings) plus
//  the local security section. Privacy trailing values come from TDLib rules
//  (with (+N) exception counts) or newChatPrivacySettings for Messages.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../app/navo_router.dart';
import '../auth/account_deletion_flow.dart';
import '../auth/account_store.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import 'account_backup_view.dart';
import 'app_lock_controller.dart';
import 'app_lock_view.dart';
import 'auto_delete_view.dart';
import 'privacy_detail_views.dart';
import 'privacy_rule_options.dart';
import 'two_step_verification_view.dart';

class PrivacySecurityView extends StatefulWidget {
  const PrivacySecurityView({super.key});

  @override
  State<PrivacySecurityView> createState() => _PrivacySecurityViewState();
}

class _PrivacySecurityViewState extends State<PrivacySecurityView> {
  final TdClient _client = TdClient.shared;
  final Map<String, ({String labelKey, int exceptionCount})> _ruleValue = {};
  String _messagesValue = '';
  String _twoStep = '';
  late final int _readDateClient;
  bool? _showReadTime;
  bool _changingReadTime = false;
  bool get _currentReadDate =>
      mounted &&
      _client.isClientActiveForSlot(_client.activeSlot, _readDateClient);

  bool _listingKeys = false;
  Future<void> _loginPasskeys() async {
    bool active() =>
        _currentReadDate &&
        !AppLockController.shared.locked &&
        !AppLockController.shared.decoyMode;
    if (_listingKeys || !active()) return;
    _listingKeys = true;
    try {
      while (active()) {
        final response = await _client.queryTo({
          '@type': 'getLoginPasskeys',
        }, _readDateClient);
        if (!active() || !mounted) return;
        final keys = response.objects('passkeys');
        if (keys == null || response.type != 'passkeys') {
          throw const FormatException();
        }
        final local = MaterialLocalizations.of(context);
        String date(int timestamp) {
          final time = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
          return '${local.formatMediumDate(time)}  ${local.formatTimeOfDay(TimeOfDay.fromDateTime(time))}';
        }

        final selected = await showDialog<TdObject>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(AppStrings.t(AppStringKeys.navoPasskeys)),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (keys.isEmpty)
                    Text(AppStrings.t(AppStringKeys.navoNoPasskeys)),
                  for (final key in keys)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(key.str('name') ?? ''),
                      subtitle: Text(
                        [
                          date(key.integer('addition_date')!),
                          if ((key.integer('last_usage_date') ?? 0) > 0)
                            AppStrings.t(
                              AppStringKeys.privacySessionLastActive,
                              {'value1': date(key.integer('last_usage_date')!)},
                            ),
                        ].join('\n'),
                      ),
                      trailing: IconButton(
                        tooltip: local.deleteButtonTooltip,
                        onPressed: () => Navigator.pop(ctx, key),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(local.closeButtonLabel),
              ),
            ],
          ),
        );
        if (selected == null || !active() || !mounted) return;
        if (!await confirmDialog(
          context,
          title: local.deleteButtonTooltip,
          message:
              '${selected.str("name")}\n\n${AppStrings.t(AppStringKeys.navoRemovePasskey)}',
          destructive: true,
          confirmText: local.deleteButtonTooltip,
        ))
          continue;
        if (!active()) return;
        await _client.queryTo({
          '@type': 'removeLoginPasskey',
          'passkey_id': selected.str('id')!,
        }, _readDateClient);
      }
    } catch (_) {
      if (active() && mounted)
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      _listingKeys = false;
    }
  }

  Future<void> _readTime({bool edit = false}) async {
    if (!_currentReadDate || _changingReadTime) return;
    _changingReadTime = true;
    try {
      final data = await _client.queryTo({
        '@type': 'getReadDatePrivacySettings',
      }, _readDateClient);
      if (!_currentReadDate || !mounted) return;
      final enabled = data['show_read_date'] == true;
      setState(() => _showReadTime = enabled);
      if (!edit) return;
      final next = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(AppStrings.t(AppStringKeys.shareReadTime)),
          content: Text(AppStrings.t(AppStringKeys.shareReadTimeNote)),
          actions: [
            for (final option in [false, true])
              TextButton(
                onPressed: () => Navigator.pop(ctx, option),
                child: Text(
                  AppStrings.t(
                    option
                        ? AppStringKeys.privacyEnabled
                        : AppStringKeys.privacyDisabled,
                  ),
                ),
              ),
          ],
        ),
      );
      if (!_currentReadDate || next == null || next == enabled) return;
      await _client.queryTo({
        '@type': 'setReadDatePrivacySettings',
        'settings': {
          '@type': 'readDatePrivacySettings',
          'show_read_date': next,
        },
      }, _readDateClient);
      if (_currentReadDate) setState(() => _showReadTime = next);
    } catch (_) {
      if (mounted && edit)
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      _changingReadTime = false;
    }
  }

  int? _accountTtlDays;
  bool _accountTtlBusy = false;
  bool _deletingAccount = false;
  bool _deleteFlowOpen = false;
  StreamSubscription<Map<String, dynamic>>? _sub;

  static const _privacySettings = <(String key, String setting)>[
    (AppStringKeys.privacyPhoneNumber, 'userPrivacySettingShowPhoneNumber'),
    (AppStringKeys.privacyLastSeen, 'userPrivacySettingShowStatus'),
    (
      AppStringKeys.privacyGroupsAndChannels,
      'userPrivacySettingAllowChatInvites',
    ),
    (AppStringKeys.privacyCalls, 'userPrivacySettingAllowCalls'),
    (AppStringKeys.privacyProfilePhoto, 'userPrivacySettingShowProfilePhoto'),
    (AppStringKeys.privacyBio, 'userPrivacySettingShowBio'),
    (AppStringKeys.privacyGifts, 'userPrivacySettingAutosaveGifts'),
    (AppStringKeys.privacyBirthday, 'userPrivacySettingShowBirthdate'),
    (AppStringKeys.privacySavedMusic, 'userPrivacySettingShowProfileAudio'),
    (
      AppStringKeys.privacyForwardedMessages,
      'userPrivacySettingShowLinkInForwardedMessages',
    ),
    (
      AppStringKeys.privacyVoiceMessages,
      'userPrivacySettingAllowPrivateVoiceAndVideoNoteMessages',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _readDateClient = _client.requestClientId;
    unawaited(_readTime());
    _sub = _client.subscribe().listen(_onUpdate);
    _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateUserPrivacySettingRules') return;
    final setting = update.obj('setting')?.type;
    if (setting == null) return;
    final rules =
        update.obj('rules')?.objects('rules') ?? const <Map<String, dynamic>>[];
    final snap = PrivacyRulesSnapshot.parse(rules);
    if (!mounted) return;
    setState(
      () => _ruleValue[setting] = (
        labelKey: snap.base.labelKey,
        exceptionCount: snap.exceptionCount,
      ),
    );
  }

  Future<void> _load() async {
    for (final entry in _privacySettings) {
      unawaited(_loadRule(entry.$2));
    }
    unawaited(_loadMessages());
    unawaited(_loadAccountTtl());
    try {
      final state = await _client.query({'@type': 'getPasswordState'});
      if (mounted) {
        setState(
          () => _twoStep = (state.boolean('has_password') ?? false)
              ? AppStringKeys.privacyEnabled
              : AppStringKeys.privacyDisabled,
        );
      }
    } catch (_) {}
  }

  Future<void> _loadRule(String setting) async {
    try {
      final res = await _client.query({
        '@type': 'getUserPrivacySettingRules',
        'setting': {'@type': setting},
      });
      final rules = res.objects('rules') ?? const <Map<String, dynamic>>[];
      final snap = PrivacyRulesSnapshot.parse(rules);
      if (mounted) {
        setState(
          () => _ruleValue[setting] = (
            labelKey: snap.base.labelKey,
            exceptionCount: snap.exceptionCount,
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _loadMessages() async {
    try {
      final res = await _client.query({'@type': 'getNewChatPrivacySettings'});
      final allow = res.boolean('allow_new_chats_from_unknown_users') ?? true;
      final key = allow
          ? AppStringKeys.privacyVisibilityEveryone
          : AppStringKeys.privacyVisibilityContacts;
      if (mounted) setState(() => _messagesValue = key);
    } catch (_) {}
  }

  String _ruleSummary(String setting) {
    final v = _ruleValue[setting];
    if (v == null) return '';
    return formatPrivacySummary(AppStrings.t(v.labelKey), v.exceptionCount);
  }

  Future<void> _open(Widget screen) =>
      NavoRouter.pushPage<void>(context, screen);

  Future<void> _loadAccountTtl() async {
    final slot = context.read<AccountStore>().activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return;
    try {
      final result = await _client.queryTo({
        '@type': 'getAccountTtl',
      }, clientId);
      if (mounted && context.read<AccountStore>().activeSlot == slot) {
        setState(() => _accountTtlDays = result.integer('days'));
      }
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    }
  }

  String _accountTtlLabel(int? days) {
    if (days == null) return '';
    const choices = <int, int>{30: 1, 90: 3, 180: 6, 365: 12, 548: 18, 730: 24};
    final months = choices[days];
    if (months == null) {
      return AppStrings.t(AppStringKeys.privacyAwayDays, {'value1': days});
    }
    return AppStrings.t(
      months == 1
          ? AppStringKeys.privacyAwayMonth
          : AppStringKeys.privacyAwayMonths,
      {'value1': months},
    );
  }

  Future<void> _chooseAccountTtl() async {
    if (_accountTtlBusy || _deleteFlowOpen) return;
    final slot = context.read<AccountStore>().activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null) return;
    const choices = [30, 90, 180, 365, 548, 730];
    final days = await showNavoGlassActionSheet<int>(
      context: context,
      title: AppStringKeys.privacyIfAway,
      message: AppStringKeys.privacyIfAwayDescription,
      actions: [
        for (final choice in choices)
          NavoGlassAction(label: _accountTtlLabel(choice), value: choice),
      ],
    );
    if (days == null ||
        !mounted ||
        context.read<AccountStore>().activeSlot != slot ||
        days == _accountTtlDays) {
      return;
    }
    setState(() => _accountTtlBusy = true);
    try {
      await _client.queryTo({
        '@type': 'setAccountTtl',
        'ttl': {'@type': 'accountTtl', 'days': days},
      }, clientId);
      await _loadAccountTtl();
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _accountTtlBusy = false);
    }
  }

  Future<void> _deleteAccount() async {
    if (_deleteFlowOpen || _accountTtlBusy) return;
    _deleteFlowOpen = true;
    setState(() => _deletingAccount = true);
    try {
      final accounts = context.read<AccountStore>();
      final account = accounts.activeSummary;
      await requestTelegramAccountDeletion(
        context,
        slot: accounts.activeSlot,
        accountLabel: account?.phone.isNotEmpty == true
            ? account!.phone
            : account?.name,
      );
    } finally {
      _deleteFlowOpen = false;
      if (mounted) setState(() => _deletingAccount = false);
    }
  }

  VoidCallback _openRule(String titleKey, String setting) {
    return () {
      unawaited(_open(PrivacyRuleView(title: titleKey, setting: setting)));
    };
  }

  Future<void> _openMessagesPrivacy() async {
    final changes = PresentationChangeTracker<Object>();
    await _open(MessagesPrivacyView(changeTracker: changes));
    if (mounted && changes.changed) await _loadMessages();
  }

  Future<void> _openTwoStepVerification() async {
    final changes = PresentationChangeTracker<Object>();
    await _open(TwoStepVerificationView(changeTracker: changes));
    if (!mounted || !changes.changed) return;
    final state = await _client.query({'@type': 'getPasswordState'});
    if (!mounted) return;
    setState(
      () => _twoStep = (state.boolean('has_password') ?? false)
          ? AppStringKeys.privacyEnabled
          : AppStringKeys.privacyDisabled,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.privacySecurityTitle)),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    14,
                    AppSpacing.xxl,
                    24,
                  ),
                  children: [
                    _privacyGroup([
                      _PrivacyRow(
                        AppStringKeys.privacyPhoneNumber,
                        _ruleSummary('userPrivacySettingShowPhoneNumber'),
                        () {
                          unawaited(_open(const PhonePrivacyView()));
                        },
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyLastSeen,
                        _ruleSummary('userPrivacySettingShowStatus'),
                        _openRule(
                          AppStringKeys.privacyLastSeen,
                          'userPrivacySettingShowStatus',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.shareReadTime,
                        _showReadTime == null
                            ? '…'
                            : AppStrings.t(
                                _showReadTime!
                                    ? AppStringKeys.privacyEnabled
                                    : AppStringKeys.privacyDisabled,
                              ),
                        () => unawaited(_readTime(edit: true)),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyGroupsAndChannels,
                        _ruleSummary('userPrivacySettingAllowChatInvites'),
                        _openRule(
                          AppStringKeys.privacyGroupsAndChannels,
                          'userPrivacySettingAllowChatInvites',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyCalls,
                        _ruleSummary('userPrivacySettingAllowCalls'),
                        () {
                          unawaited(_open(const CallsPrivacyView()));
                        },
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyProfilePhoto,
                        _ruleSummary('userPrivacySettingShowProfilePhoto'),
                        _openRule(
                          AppStringKeys.privacyProfilePhoto,
                          'userPrivacySettingShowProfilePhoto',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyBio,
                        _ruleSummary('userPrivacySettingShowBio'),
                        _openRule(
                          AppStringKeys.privacyBio,
                          'userPrivacySettingShowBio',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyGifts,
                        _ruleSummary('userPrivacySettingAutosaveGifts'),
                        _openRule(
                          AppStringKeys.privacyGifts,
                          'userPrivacySettingAutosaveGifts',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyBirthday,
                        _ruleSummary('userPrivacySettingShowBirthdate'),
                        _openRule(
                          AppStringKeys.privacyBirthday,
                          'userPrivacySettingShowBirthdate',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacySavedMusic,
                        _ruleSummary('userPrivacySettingShowProfileAudio'),
                        _openRule(
                          AppStringKeys.privacySavedMusic,
                          'userPrivacySettingShowProfileAudio',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyForwardedMessages,
                        _ruleSummary(
                          'userPrivacySettingShowLinkInForwardedMessages',
                        ),
                        _openRule(
                          AppStringKeys.privacyForwardedMessages,
                          'userPrivacySettingShowLinkInForwardedMessages',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyVoiceMessages,
                        _ruleSummary(
                          'userPrivacySettingAllowPrivateVoiceAndVideoNoteMessages',
                        ),
                        _openRule(
                          AppStringKeys.privacyVoiceMessages,
                          'userPrivacySettingAllowPrivateVoiceAndVideoNoteMessages',
                        ),
                      ),
                      _PrivacyRow(
                        AppStringKeys.privacyMessages,
                        _messagesValue.isEmpty
                            ? ''
                            : AppStrings.t(_messagesValue),
                        () {
                          unawaited(_openMessagesPrivacy());
                        },
                      ),
                    ]),
                    const SizedBox(height: 14),
                    _securityGroup([
                      _SecurityRow(
                        HeroAppIcons.lock.data,
                        AppStrings.t(AppStringKeys.privacyTwoStepVerification),
                        _twoStep,
                        () {
                          unawaited(_openTwoStepVerification());
                        },
                      ),
                      _SecurityRow(
                        Icons.key_outlined,
                        AppStrings.t(AppStringKeys.navoPasskeys),
                        '',
                        () => unawaited(_loginPasskeys()),
                      ),
                      _SecurityRow(
                        HeroAppIcons.shieldHalved.data,
                        AppStringKeys.appLockTitle,
                        '',
                        () => _open(const AppLockView()),
                      ),
                      _SecurityRow(
                        HeroAppIcons.mobileScreenButton.data,
                        AppStrings.t(AppStringKeys.privacyLoggedInDevices),
                        '',
                        () => _open(const ActiveSessionsView()),
                      ),
                      _SecurityRow(
                        HeroAppIcons.key.data,
                        AppStrings.t(AppStringKeys.accountBackupTitle),
                        '',
                        () => _open(const AccountBackupView()),
                      ),
                      _SecurityRow(
                        HeroAppIcons.users.data,
                        AppStrings.t(AppStringKeys.privacyBlockedUsers),
                        '',
                        () => _open(const BlockedUsersView()),
                      ),
                      _SecurityRow(
                        HeroAppIcons.stopwatch.data,
                        AppStringKeys.chatInfoAutoDeleteMessages,
                        '',
                        () => _open(const AutoDeleteView()),
                      ),
                    ]),
                    const SizedBox(height: 14),
                    _dangerGroup(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _privacyGroup(List<_PrivacyRow> rows) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 6),
          child: Text(
            AppStrings.t(AppStringKeys.privacySectionTitle),
            style: AppTextStyle.footnote(c.textTertiary),
          ),
        ),
        SettingsCard(
          children: [
            for (final row in rows) ...[
              NavigationRow(
                onTap: row.onTap,
                minHeight: 52,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                title: Text(
                  row.title.l10n(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.bodyLarge(c.textPrimary),
                ),
                trailing: row.value.isEmpty
                    ? null
                    : Text(
                        row.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.callout(c.textSecondary),
                      ),
              ),
              if (row != rows.last) const InsetDivider(leadingInset: 16),
            ],
          ],
        ),
      ],
    );
  }

  Widget _securityGroup(List<_SecurityRow> rows) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 6),
          child: Text(
            AppStrings.t(AppStringKeys.privacySecuritySectionTitle),
            style: AppTextStyle.footnote(c.textTertiary),
          ),
        ),
        SettingsCard(
          children: [
            for (final row in rows) ...[
              NavigationRow(
                onTap: row.onTap,
                minHeight: 52,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                gap: 14,
                leading: Icon(row.icon, size: 20, color: context.colors.action),
                title: Text(
                  row.title.l10n(context),
                  style: AppTextStyle.bodyLarge(c.textPrimary),
                ),
                trailing: row.value.isEmpty
                    ? null
                    : Text(
                        row.value.l10n(context),
                        style: AppTextStyle.callout(c.textSecondary),
                      ),
                showChevron: row.onTap != null,
              ),
              if (row != rows.last) const InsetDivider(leadingInset: 50),
            ],
          ],
        ),
      ],
    );
  }

  Widget _dangerGroup() {
    final red = Theme.of(context).colorScheme.error;
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 6),
          child: Text(
            AppStrings.t(AppStringKeys.privacyDangerZone),
            style: AppTextStyle.footnote(red),
          ),
        ),
        SettingsCard.rows(
          children: [
            ListTile(
              leading: Icon(HeroAppIcons.stopwatch.data, color: red),
              title: Text(AppStrings.t(AppStringKeys.privacyIfAway)),
              trailing: Text(
                _accountTtlBusy ? '…' : _accountTtlLabel(_accountTtlDays),
                style: AppTextStyle.callout(c.textSecondary),
              ),
              onTap: _chooseAccountTtl,
            ),
            const InsetDivider(leadingInset: 50),
            ListTile(
              leading: Icon(HeroAppIcons.trash.data, color: red),
              title: Text(
                AppStrings.t(AppStringKeys.privacyDeleteTelegramAccount),
                style: AppTextStyle.bodyLarge(red),
              ),
              trailing: _deletingAccount
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: red,
                      ),
                    )
                  : null,
              onTap: _deleteAccount,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            AppStrings.t(AppStringKeys.privacyDangerWarning),
            style: AppTextStyle.footnote(red),
          ),
        ),
      ],
    );
  }
}

class _PrivacyRow {
  _PrivacyRow(this.title, this.value, this.onTap);
  final String title;
  final String value;
  final VoidCallback onTap;
}

class _SecurityRow {
  _SecurityRow(this.icon, this.title, this.value, this.onTap);
  final IconData icon;
  final String title;
  final String value;
  final VoidCallback? onTap;
}
