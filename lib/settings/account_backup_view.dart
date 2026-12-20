import 'package:navo/components/section_label.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../auth/account_backup_service.dart';
import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../platform/navo_clipboard.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';

class AccountBackupView extends StatefulWidget {
  const AccountBackupView({
    super.key,
    this.showCreateAction = true,
    this.closeAfterRestore = false,
    this.returnToPhoneOnBack = false,
    this.excludeLoggedInBackups = false,
    this.changeTracker,
  });

  final bool showCreateAction;
  final bool closeAfterRestore;
  final bool returnToPhoneOnBack;
  final bool excludeLoggedInBackups;
  final PresentationChangeTracker<Object>? changeTracker;

  @override
  State<AccountBackupView> createState() => _AccountBackupViewState();
}

class _AccountBackupViewState extends State<AccountBackupView> {
  final _service = AccountBackupService.shared;
  final _dateFormat = DateFormat.yMMMd().add_jm();
  var _loading = true;
  var _working = false;
  var _enabled = true;
  String? _lastError;
  var _undecryptableCount = 0;
  List<AccountSessionBackup> _backups = const [];
  List<AccountSessionBackup> _iCloudBackups = const [];
  var _iCloudUnlocked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final enabled = await _service.isEnabled;
      final backups = widget.excludeLoggedInBackups
          ? await _service.listRestorableBackups()
          : await _service.listBackups();
      if (mounted) {
        setState(() {
          _enabled = enabled;
          _backups = backups;
          _lastError = _service.lastError;
          _undecryptableCount = _service.undecryptableCount;
        });
      }
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setEnabled(bool value) async {
    if (_working) return;
    if (!value) {
      final ok = await confirmDialog(
        context,
        title: AppStringKeys.accountBackupDisableConfirmTitle,
        message: AppStringKeys.accountBackupDisableConfirmMessage,
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _enabled = value;
      _working = true;
      if (!value) {
        _backups = const [];
        _lastError = null;
        _undecryptableCount = 0;
      }
    });
    try {
      await _service.setEnabled(value);
      if (value &&
          widget.showCreateAction &&
          AccountBackupService.isPlatformSupported) {
        await _service.backupAllReadyAccountsIfEnabled();
      }
      widget.changeTracker?.markAffected('account-backup-settings');
      await _load();
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _backupActive() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final backup = await _service.backupActiveAccount();
      widget.changeTracker?.record(PresentationMutationKind.created, backup.id);
      await _load();
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.accountBackupSaved, {
            'value1': _formatBytes(backup.sizeBytes),
          }),
        );
      }
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _unlockICloud() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final backups = await _service.listICloudBackups(
        authenticationReason: AppStrings.t(
          AppStringKeys.accountBackupICloudAuthReason,
        ),
        excludeLoggedIn: widget.excludeLoggedInBackups,
      );
      if (mounted) {
        setState(() {
          _iCloudBackups = backups;
          _iCloudUnlocked = true;
        });
      }
    } catch (error) {
      if (mounted) {
        showToast(context, AccountBackupService.formatBackupError(error));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreICloud(AccountSessionBackup backup) async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.accountBackupRestoreTitle,
      message: AppStringKeys.accountBackupRestoreMessage,
      confirmText: AppStringKeys.accountBackupRestore,
    );
    if (!ok || !mounted || _working) return;
    final auth = context.read<AuthManager>();
    final accounts = context.read<AccountStore>();
    setState(() => _working = true);
    int? importedRecoverySlot;
    var recoveryHandedToAccountStore = false;
    try {
      // Authenticate again at the moment the credential is used. Never trust
      // a session string retained in a previously unlocked widget state.
      final fresh = await _service.listICloudBackups(
        authenticationReason: AppStrings.t(
          AppStringKeys.accountBackupICloudAuthReason,
        ),
      );
      final match = fresh.where((item) => item.id == backup.id).firstOrNull;
      if (match == null) {
        throw StateError('iCloud backup is no longer available');
      }
      if (match.recoveryState == ICloudRecoveryCredentialState.invalid) {
        throw const TdSessionRestoreException(
          'Saved iCloud recovery session has been revoked',
        );
      }
      final sourceSlot = await _service.importVerifiedICloudRecovery(match);
      importedRecoverySlot = sourceSlot;
      // Restoring from the canonical cloud credential must mint only the new
      // device session. It must not enroll a second recovery session.
      auth.configureICloudBackupForLogin(false);
      final result = await accounts.createFreshSessionFromRestoredSlot(
        sourceSlot,
        auth,
      );
      recoveryHandedToAccountStore = true;
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            result.needsInteractiveLogin
                ? AppStringKeys.accountBackupFreshSessionInteractive
                : AppStringKeys.accountBackupFreshSessionReady,
            {'value1': '${result.slot}'},
          ),
        );
        if (widget.closeAfterRestore) Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted && _isInvalidSessionError(error)) {
        if (importedRecoverySlot != null &&
            importedRecoverySlot != TdClient.shared.activeSlot &&
            TdClient.shared.configuredSlots.contains(importedRecoverySlot)) {
          await TdClient.shared.discardTransientSlot(importedRecoverySlot);
          importedRecoverySlot = null;
        }
        try {
          await _service.markICloudRecoveryInvalid(backup.id, reason: error);
        } catch (markError) {
          debugPrint('Unable to mark iCloud recovery invalid: $markError');
        }
        if (mounted) {
          final useLogin = await confirmDialog(
            context,
            title: AppStringKeys.accountBackupInvalidTitle,
            message: AppStrings.t(
              AppStringKeys.accountBackupICloudFallbackMessage,
              {'value1': backup.displayName},
            ),
            confirmText: AppStringKeys.accountBackupICloudFallbackAction,
          );
          if (useLogin && mounted) {
            auth.prepareICloudRecoveryFallback(backup.phone);
            accounts.resetActiveLoginToPhone(auth, forceClientReset: true);
            if (widget.closeAfterRestore && mounted) {
              Navigator.of(context).pop();
            }
          }
        }
      } else if (mounted) {
        showToast(context, AccountBackupService.formatBackupError(error));
      }
    } finally {
      if (!recoveryHandedToAccountStore &&
          importedRecoverySlot != null &&
          importedRecoverySlot != TdClient.shared.activeSlot &&
          TdClient.shared.configuredSlots.contains(importedRecoverySlot)) {
        await TdClient.shared.discardTransientSlot(importedRecoverySlot);
      }
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _deleteICloud(AccountSessionBackup backup) async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.accountBackupICloudDeleteTitle,
      message: AppStringKeys.accountBackupICloudDeleteMessage,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!ok || !mounted || _working) return;
    setState(() => _working = true);
    try {
      await _service.revokeICloudRecoveryBackup(
        backup,
        authenticationReason: AppStrings.t(
          AppStringKeys.accountBackupICloudAuthReason,
        ),
      );
      widget.changeTracker?.record(PresentationMutationKind.removed, backup.id);
      if (mounted) {
        setState(
          () => _iCloudBackups = _iCloudBackups
              .where((item) => item.id != backup.id)
              .toList(),
        );
      }
    } catch (error) {
      if (mounted) {
        showToast(context, AccountBackupService.formatBackupError(error));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  bool _isInvalidSessionError(Object error) {
    if (AccountBackupService.isDefinitiveRecoveryRevocation(error)) return true;
    final text = error.toString().toLowerCase();
    return text.contains('session is invalid') ||
        text.contains('has been revoked') ||
        text.contains('requires reauthorization') ||
        text.contains('not authorized') ||
        text.contains('request aborted') ||
        text.contains('authorizationstatewaitphonenumber');
  }

  Future<bool> _handleInvalidSavedSession(
    AccountSessionBackup backup,
    Object error,
  ) async {
    if (!_isInvalidSessionError(error)) return false;
    final delete = await confirmDialog(
      context,
      title: AppStringKeys.accountBackupInvalidTitle,
      message: AppStrings.t(AppStringKeys.accountBackupInvalidMessage, {
        'value1': backup.displayName,
      }),
      confirmText: AppStringKeys.accountBackupDeleteInvalidSession,
      destructive: true,
    );
    if (!mounted) return true;
    if (delete) {
      await _service.delete(backup);
      widget.changeTracker?.record(PresentationMutationKind.removed, backup.id);
      await _load();
    }
    return true;
  }

  Future<void> _showInvalidImportedSessionAlert() async {
    await confirmDialog(
      context,
      title: AppStringKeys.accountBackupInvalidTitle,
      message: AppStringKeys.accountBackupInvalidImportedMessage,
      showCancel: false,
    );
  }

  Future<void> _copyPyrogramSession() async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.accountBackupCopyPyrogramTitle,
      message: AppStringKeys.accountBackupCopyPyrogramMessage,
      confirmText: AppStringKeys.accountBackupCopyPyrogramSession,
    );
    if (!ok || !mounted || _working) return;
    setState(() => _working = true);
    try {
      final backup = await _service.exportActiveSession();
      await Clipboard.setData(ClipboardData(text: backup.sessionString));
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.accountBackupCopied));
      }
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restore(AccountSessionBackup backup) async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.accountBackupRestoreTitle,
      message: AppStringKeys.accountBackupRestoreMessage,
      confirmText: AppStringKeys.accountBackupRestore,
    );
    if (!ok || !mounted || _working) return;
    setState(() => _working = true);
    try {
      final slot = await _service.restore(backup);
      await _handleRestoredSlot(
        slot,
        toastKey: AppStringKeys.accountBackupRestored,
      );
    } catch (error) {
      final handled = await _handleInvalidSavedSession(backup, error);
      if (!mounted) return;
      if (!handled) {
        showToast(context, error.toString());
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _loadPyrogramSession() async {
    if (_working) return;
    final sessionString = await showGlassSheet<String>(
      context: context,
      isScrollable: false,
      builder: (_) => const _PyrogramSessionImportSheet(),
    );
    if (sessionString == null || sessionString.trim().isEmpty || !mounted) {
      return;
    }

    setState(() => _working = true);
    try {
      final slot = await _service.restoreSessionString(sessionString);
      await _handleRestoredSlot(
        slot,
        toastKey: AppStringKeys.accountBackupImported,
      );
    } catch (error) {
      if (mounted && _isInvalidSessionError(error)) {
        await _showInvalidImportedSessionAlert();
      } else if (mounted) {
        showToast(context, error.toString());
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _handleRestoredSlot(int slot, {required String toastKey}) async {
    widget.changeTracker?.markAffected('account-restore');
    final auth = context.read<AuthManager>();
    final accounts = context.read<AccountStore>();
    auth.reloadAuthState();
    await accounts.refresh();
    if (!mounted) return;

    showToast(context, AppStrings.t(toastKey, {'value1': '$slot'}));
    if (widget.closeAfterRestore && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _delete(AccountSessionBackup backup) async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.accountBackupDeleteTitle,
      message: AppStringKeys.accountBackupDeleteMessage,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!ok || !mounted || _working) return;
    setState(() => _working = true);
    try {
      await _service.delete(backup);
      widget.changeTracker?.record(PresentationMutationKind.removed, backup.id);
      await _load();
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _close() {
    final router = GoRouter.maybeOf(context);
    // A restored/repeated login navigation may already contain this page more
    // than once. Closing one copy must not reveal an identical recovery page.
    // Scope the unwind to this login route; never consume other settings pages.
    const loginRestorePath = '/login/account-restore';
    if (widget.returnToPhoneOnBack &&
        router != null &&
        router.state.uri.path == loginRestorePath &&
        router.canPop()) {
      do {
        router.pop(true);
      } while (router.canPop() && router.state.uri.path == loginRestorePath);
      return;
    }
    Navigator.of(context).pop(widget.returnToPhoneOnBack ? true : null);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopScope(
      canPop: !widget.returnToPhoneOnBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.returnToPhoneOnBack) {
          _close();
        }
      },
      child: DefaultTextStyle(
        style: AppTextStyle.body(c.textPrimary),
        child: CupertinoPageScaffold(
          backgroundColor: opaqueSurfaceColor(context),
          child: ChatWallpaperLayer(
            child: Column(
              children: [
                NavHeader(
                  title: AppStrings.t(AppStringKeys.accountBackupTitle),
                  onBack: _close,
                ),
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
                        if (widget.showCreateAction) ...[
                          _enabledSwitch(),
                          const SizedBox(height: 12),
                          _actionButton(),
                          const SizedBox(height: 8),
                          _copyPyrogramButton(),
                          const SizedBox(height: 8),
                          _loadPyrogramButton(),
                        ] else
                          _loadPyrogramButton(),
                        const SizedBox(height: 12),
                        _notice(),
                        const SizedBox(height: 18),
                        _sectionTitle(AppStringKeys.accountBackupSessions),
                        if (_loading)
                          const Padding(
                            padding: EdgeInsets.only(top: 24),
                            child: Center(child: NavoBusyIndicator()),
                          )
                        else if (!AccountBackupService.isPlatformSupported)
                          _empty(AppStringKeys.accountBackupUnsupportedPlatform)
                        else if (_backups.isEmpty)
                          _empty(AppStringKeys.accountBackupEmpty)
                        else
                          _backupList(),
                        if (!_loading &&
                            AccountBackupService.isPlatformSupported &&
                            _undecryptableCount > 0) ...[
                          const SizedBox(height: 12),
                          _statusText(
                            AppStrings.t(
                              AppStringKeys.accountBackupUndecryptable,
                              {'value1': '$_undecryptableCount'},
                            ),
                          ),
                        ],
                        if (!_loading &&
                            AccountBackupService.isPlatformSupported &&
                            _backups.isEmpty &&
                            (_lastError?.isNotEmpty ?? false)) ...[
                          const SizedBox(height: 12),
                          _statusText(
                            AppStrings.t(AppStringKeys.accountBackupLastError, {
                              'value1': _lastError!,
                            }),
                          ),
                        ],
                        if (!widget.showCreateAction &&
                            AccountBackupService.isICloudPlatformSupported) ...[
                          const SizedBox(height: 22),
                          _sectionTitle(AppStringKeys.accountBackupICloudTitle),
                          _tileButton(
                            icon: HeroAppIcons.key,
                            title: AppStringKeys.accountBackupICloudUnlock,
                            onTap: _working ? null : _unlockICloud,
                          ),
                          const SizedBox(height: 8),
                          _statusText(
                            AppStrings.t(
                              AppStringKeys.accountBackupICloudNotice,
                            ),
                          ),
                          if (_iCloudUnlocked) ...[
                            const SizedBox(height: 12),
                            if (_iCloudBackups.isEmpty)
                              _empty(AppStringKeys.accountBackupICloudEmpty)
                            else
                              _iCloudBackupList(),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _actionButton() {
    final c = context.colors;
    final onTap =
        _working || !_enabled || !AccountBackupService.isPlatformSupported
        ? null
        : _backupActive;
    return glassCard(
      child: NavigationRow(
        onTap: onTap,
        enabled: onTap != null,
        minHeight: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        leading: Icon(
          HeroAppIcons.key.data,
          size: 20,
          color: context.colors.action,
        ),
        title: Text(
          AppStrings.t(AppStringKeys.accountBackupCreate),
          style: AppTextStyle.bodyLarge(c.textPrimary),
        ),
        trailing: _working
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CupertinoActivityIndicator(radius: 9),
              )
            : null,
        showChevron: !_working,
      ),
    );
  }

  Widget _copyPyrogramButton() {
    return _tileButton(
      icon: HeroAppIcons.code,
      title: AppStringKeys.accountBackupCopyPyrogramSession,
      onTap: _working || !AccountBackupService.isPlatformSupported
          ? null
          : _copyPyrogramSession,
    );
  }

  Widget _loadPyrogramButton() {
    return _tileButton(
      icon: HeroAppIcons.upload,
      title: AppStringKeys.accountBackupLoadPyrogramSession,
      onTap: _working || !AccountBackupService.isPlatformSupported
          ? null
          : _loadPyrogramSession,
    );
  }

  Widget _tileButton({
    required AppIconData icon,
    required String title,
    required VoidCallback? onTap,
  }) {
    final c = context.colors;
    final enabled = onTap != null;
    // Dim colors instead of Opacity-over-FrostedCard (BackdropFilter + Impeller).
    final iconAlpha = enabled ? 1.0 : 0.45;
    final titleColor = c.textPrimary.withValues(alpha: enabled ? 1 : 0.45);
    return glassCard(
      child: NavigationRow(
        onTap: onTap,
        enabled: enabled,
        minHeight: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        leading: Icon(
          icon.data,
          size: 20,
          color: context.colors.action.withValues(alpha: iconAlpha),
        ),
        title: Text(
          title.l10n(context),
          style: AppTextStyle.bodyLarge(titleColor),
        ),
        trailing: _working
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CupertinoActivityIndicator(radius: 9),
              )
            : null,
        showChevron: !_working,
      ),
    );
  }

  Widget _enabledSwitch() {
    return SettingsCard.rows(
      children: [
        SettingsSwitchRow(
          title: AppStringKeys.accountBackupEnabled,
          value: _enabled,
          onChanged: AccountBackupService.isPlatformSupported && !_working
              ? _setEnabled
              : (_) {},
          leading: Icon(
            HeroAppIcons.key.data,
            size: 20,
            color: context.colors.action,
          ),
        ),
      ],
    );
  }

  Widget _notice() {
    final c = context.colors;
    return Text(
      AppStrings.t(_platformNoticeKey()),
      style: AppTextStyle.footnote(c.textTertiary).copyWith(height: 1.35),
    );
  }

  String _platformNoticeKey() {
    if (!AccountBackupService.isPlatformSupported) {
      return AppStringKeys.accountBackupUnsupportedPlatform;
    }
    if (Platform.isAndroid) return AppStringKeys.accountBackupNoticeAndroid;
    if (Platform.isWindows) return AppStringKeys.accountBackupNoticeWindows;
    if (Platform.isIOS || Platform.isMacOS) {
      return AppStringKeys.accountBackupNoticeApple;
    }
    return AppStringKeys.accountBackupNotice;
  }

  Widget _statusText(String text) {
    final c = context.colors;
    return Text(
      text,
      style: AppTextStyle.footnote(c.textTertiary).copyWith(height: 1.35),
    );
  }

  Widget _sectionTitle(String title) => NavoSectionLabel(
    title: Text(title.l10n(context)),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _empty(String message) {
    final c = context.colors;
    return glassCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        child: Text(
          message.l10n(context),
          textAlign: TextAlign.center,
          style: AppTextStyle.callout(c.textSecondary),
        ),
      ),
    );
  }

  Widget _backupList() {
    return SettingsCard(
      children: [
        for (final backup in _backups) ...[
          _BackupRow(
            backup: backup,
            subtitle:
                '${_dateFormat.format(backup.createdAt.toLocal())} · ${_formatBytes(backup.sizeBytes)}',
            userIdLabel: backup.userId == null
                ? null
                : AppStrings.t(AppStringKeys.accountBackupUserId, {
                    'value1': backup.userId,
                  }),
            onRestore: () => _restore(backup),
            onDelete: () => _delete(backup),
          ),
          if (backup != _backups.last) const InsetDivider(leadingInset: 56),
        ],
      ],
    );
  }

  Widget _iCloudBackupList() {
    return SettingsCard(
      children: [
        for (final backup in _iCloudBackups) ...[
          _BackupRow(
            backup: backup,
            subtitle:
                '${_dateFormat.format(backup.createdAt.toLocal())} · ${_formatBytes(backup.sizeBytes)}',
            userIdLabel: backup.userId == null
                ? null
                : AppStrings.t(AppStringKeys.accountBackupUserId, {
                    'value1': backup.userId,
                  }),
            onRestore: () => _restoreICloud(backup),
            onDelete: () => _deleteICloud(backup),
          ),
          if (backup != _iCloudBackups.last)
            const InsetDivider(leadingInset: 56),
        ],
      ],
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    final mb = kb / 1024;
    return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  }
}

class _PyrogramSessionImportSheet extends StatefulWidget {
  const _PyrogramSessionImportSheet();

  @override
  State<_PyrogramSessionImportSheet> createState() =>
      _PyrogramSessionImportSheetState();
}

class _PyrogramSessionImportSheetState
    extends State<_PyrogramSessionImportSheet> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await NavoClipboard.readText();
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    setState(() => _controller.text = text);
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: DefaultTextStyle(
        style: AppTextStyle.body(c.textPrimary),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, media.padding.bottom + 16),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t(
                          AppStringKeys.accountBackupLoadPyrogramTitle,
                        ),
                        style: AppTextStyle.bodyLarge(
                          c.textPrimary,
                          weight: AppTextWeight.bold,
                        ).copyWith(fontSize: 18),
                      ),
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: AppIcon(
                          HeroAppIcons.circleXmark,
                          size: 24,
                          color: c.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  AppStrings.t(AppStringKeys.accountBackupLoadPyrogramMessage),
                  style: AppTextStyle.footnote(
                    c.textSecondary,
                  ).copyWith(height: 1.35),
                ),
                const SizedBox(height: 14),
                glassSurface(
                  semantic: GlassSemantic.card,
                  enableBlur: false,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: CupertinoTextField(
                    controller: _controller,
                    autofocus: true,
                    minLines: 4,
                    maxLines: 7,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    style: AppTextStyle.callout(c.textPrimary),
                    placeholder: AppStrings.t(
                      AppStringKeys.accountBackupLoadPyrogramPlaceholder,
                    ),
                    placeholderStyle: AppTextStyle.callout(c.textTertiary),
                    decoration: null,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _SheetActionButton(
                        onPressed: _paste,
                        icon: HeroAppIcons.code,
                        label: AppStringKeys.accountBackupLoadPyrogramPaste,
                        filled: false,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SheetActionButton(
                        onPressed: _submit,
                        label: AppStringKeys.accountBackupLoadPyrogramConfirm,
                        filled: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BackupRow extends StatelessWidget {
  const _BackupRow({
    required this.backup,
    required this.subtitle,
    required this.userIdLabel,
    required this.onRestore,
    required this.onDelete,
  });

  final AccountSessionBackup backup;
  final String subtitle;
  final String? userIdLabel;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: userIdLabel == null ? 68 : 86,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(
              HeroAppIcons.circleUser.data,
              size: 24,
              color: context.colors.action,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    backup.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodyLarge(c.textPrimary),
                  ),
                  const SizedBox(height: 3),
                  if (userIdLabel != null) ...[
                    Text(
                      userIdLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption(c.textTertiary),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
                ],
              ),
            ),
            _BackupIconButton(
              icon: HeroAppIcons.arrowUp,
              color: context.colors.action,
              onTap: onRestore,
            ),
            _BackupIconButton(
              icon: HeroAppIcons.trash,
              color: context.colors.danger,
              onTap: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetActionButton extends StatelessWidget {
  const _SheetActionButton({
    required this.onPressed,
    required this.label,
    required this.filled,
    this.icon,
  });

  final VoidCallback onPressed;
  final String label;
  final bool filled;
  final AppIconData? icon;

  @override
  Widget build(BuildContext context) {
    return NavoGlassButton(
      onPressed: onPressed,
      height: 46,
      prominent: filled,
      foregroundColor: filled ? null : context.colors.action,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              AppIcon(icon!, size: 18),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label.l10n(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BackupIconButton extends StatelessWidget {
  const _BackupIconButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final AppIconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(child: AppIcon(icon, size: 22, color: color)),
      ),
    );
  }
}
