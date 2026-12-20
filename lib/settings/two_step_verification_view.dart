//
//  two_step_verification_view.dart
//
//  Official-style two-step verification settings: create / change / disable
//  password, hint, recovery email confirmation, email recovery, and pending
//  password reset. Uses TDLib setPassword / recovery APIs.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/pill_input_field.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'package:navo/app/navo_router.dart';

class TwoStepVerificationView extends StatefulWidget {
  const TwoStepVerificationView({super.key, this.changeTracker});

  final PresentationChangeTracker<Object>? changeTracker;

  @override
  State<TwoStepVerificationView> createState() =>
      _TwoStepVerificationViewState();
}

class _PasswordState {
  const _PasswordState({
    required this.hasPassword,
    required this.passwordHint,
    required this.hasRecoveryEmail,
    required this.pendingResetDate,
    this.emailPattern,
    this.codeLength = 0,
  });

  final bool hasPassword;
  final String passwordHint;
  final bool hasRecoveryEmail;
  final int pendingResetDate;
  final String? emailPattern;
  final int codeLength;

  bool get hasPendingEmailCode => codeLength > 0;
  bool get hasPendingReset => pendingResetDate > 0;

  factory _PasswordState.fromJson(Map<String, dynamic> raw) {
    final codeInfo = raw.obj('recovery_email_address_code_info');
    return _PasswordState(
      hasPassword: raw.boolean('has_password') ?? false,
      passwordHint: raw.str('password_hint') ?? '',
      hasRecoveryEmail: raw.boolean('has_recovery_email_address') ?? false,
      pendingResetDate: raw.integer('pending_reset_date') ?? 0,
      emailPattern:
          codeInfo?.str('email_address_pattern') ??
          raw.str('login_email_address_pattern'),
      codeLength: codeInfo?.integer('length') ?? 0,
    );
  }
}

class _TwoStepVerificationViewState extends State<TwoStepVerificationView> {
  final TdClient _client = TdClient.shared;
  _PasswordState? _state;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final raw = await _client.query({'@type': 'getPasswordState'});
      if (!mounted) return;
      setState(() {
        _state = _PasswordState.fromJson(raw);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toastError(e);
    }
  }

  void _toastError(Object e) {
    final msg = e is TdError ? e.message : e.toString();
    showToast(context, msg);
  }

  Future<T?> _push<T>(Widget page) {
    return NavoRouter.pushPage<T>(context, page);
  }

  Future<void> _startCreate() async {
    final password = await _push<String>(
      _TwoStepPasswordWizard(
        titleKey: AppStringKeys.twoStepCreatePasswordTitle,
        requireCurrent: false,
        onComplete: (password, hint, email) async {
          await _client.query({
            '@type': 'setPassword',
            'old_password': '',
            'new_password': password,
            'new_hint': hint,
            'set_recovery_email_address': email != null,
            'new_recovery_email_address': email ?? '',
          });
        },
      ),
    );
    if (!mounted) return;
    if (password != null) {
      widget.changeTracker?.markAffected('password-state');
      showToast(context, AppStringKeys.twoStepPasswordSet);
    }
    await _reload();
  }

  Future<void> _changePassword() async {
    final ok = await _push<bool>(
      _TwoStepPasswordWizard(
        titleKey: AppStringKeys.twoStepChangePassword,
        requireCurrent: true,
        onComplete: (password, hint, email) async {
          // Wizard collects old in [password] via current field — see below.
        },
        changeMode: true,
        setPassword: (oldPassword, newPassword, hint) async {
          await _client.query({
            '@type': 'setPassword',
            'old_password': oldPassword,
            'new_password': newPassword,
            'new_hint': hint,
            'set_recovery_email_address': false,
            'new_recovery_email_address': '',
          });
        },
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      widget.changeTracker?.markAffected('password-state');
      showToast(context, AppStringKeys.twoStepPasswordChanged);
    }
    await _reload();
  }

  Future<void> _disablePassword() async {
    final confirm = await confirmDialog(
      context,
      title: AppStringKeys.twoStepDisablePasswordConfirm,
      destructive: true,
      confirmText: AppStringKeys.twoStepDisablePassword,
    );
    if (!confirm || !mounted) return;
    final oldPassword = await _push<String>(
      _TwoStepSinglePasswordPage(
        titleKey: AppStringKeys.twoStepDisablePassword,
        fieldKey: AppStringKeys.twoStepCurrentPassword,
      ),
    );
    if (oldPassword == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _client.query({
        '@type': 'setPassword',
        'old_password': oldPassword,
        'new_password': '',
        'new_hint': '',
        'set_recovery_email_address': false,
        'new_recovery_email_address': '',
      });
      if (!mounted) return;
      widget.changeTracker?.markAffected('password-state');
      showToast(context, AppStringKeys.twoStepPasswordDisabled);
      await _reload();
    } catch (e) {
      if (mounted) _toastError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manageEmail() async {
    final state = _state;
    if (state == null) return;
    if (state.hasPendingEmailCode) {
      await _push(
        _TwoStepEmailCodePage(
          pattern: state.emailPattern ?? '',
          codeLength: state.codeLength,
        ),
      );
      if (mounted) await _reload();
      return;
    }
    final password = await _push<String>(
      _TwoStepSinglePasswordPage(
        titleKey: AppStringKeys.twoStepRecoveryEmailTitle,
        fieldKey: AppStringKeys.twoStepCurrentPassword,
      ),
    );
    if (password == null || !mounted) return;

    String? currentEmail;
    if (state.hasRecoveryEmail) {
      try {
        final raw = await _client.query({
          '@type': 'getRecoveryEmailAddress',
          'password': password,
        });
        currentEmail = raw.str('recovery_email_address');
      } catch (e) {
        if (mounted) _toastError(e);
        return;
      }
    }

    final email = await _push<String>(
      _TwoStepEmailInputPage(initial: currentEmail ?? '', showSkip: false),
    );
    if (email == null || !mounted) return;
    try {
      final result = await _client.query({
        '@type': 'setRecoveryEmailAddress',
        'password': password,
        'new_recovery_email_address': email,
      });
      widget.changeTracker?.markAffected('password-state');
      if (!mounted) return;
      final next = _PasswordState.fromJson(result);
      if (next.hasPendingEmailCode) {
        await _push(
          _TwoStepEmailCodePage(
            pattern: next.emailPattern ?? email,
            codeLength: next.codeLength,
          ),
        );
      }
      await _reload();
    } catch (e) {
      if (mounted) _toastError(e);
    }
  }

  Future<void> _forgotPassword() async {
    final state = _state;
    if (state == null) return;
    if (state.hasRecoveryEmail || state.hasPendingEmailCode) {
      try {
        final raw = await _client.query({'@type': 'requestPasswordRecovery'});
        if (!mounted) return;
        final pattern =
            raw.str('recovery_email_address_pattern') ??
            state.emailPattern ??
            '';
        final length = raw.integer('length') ?? 6;
        await _push(
          _TwoStepRecoverPasswordPage(pattern: pattern, codeLength: length),
        );
        if (mounted) await _reload();
      } catch (e) {
        if (mounted) _toastError(e);
      }
      return;
    }
    // No recovery email — start account password reset wait.
    setState(() => _busy = true);
    try {
      final result = await _client.query({'@type': 'resetPassword'});
      if (!mounted) return;
      final type = result.type;
      if (type == 'resetPasswordResultPending') {
        widget.changeTracker?.markAffected('password-state');
        await _reload();
      } else if (type == 'resetPasswordResultOk') {
        widget.changeTracker?.markAffected('password-state');
        await _reload();
        if (mounted) {
          showToast(context, AppStringKeys.twoStepPasswordDisabled);
        }
      } else if (type == 'resetPasswordResultDeclined') {
        final retry = result.integer('retry_date') ?? 0;
        showToast(
          context,
          retry > 0
              ? AppStrings.t(AppStringKeys.twoStepResetPasswordPending, {
                  'value1': _formatResetWait(retry),
                })
              : result.str('message') ?? type ?? 'reset declined',
        );
      }
    } catch (e) {
      if (mounted) _toastError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelPasswordReset() async {
    setState(() => _busy = true);
    try {
      await _client.query({'@type': 'cancelPasswordReset'});
      widget.changeTracker?.markAffected('password-state');
      if (mounted) await _reload();
    } catch (e) {
      if (mounted) _toastError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _formatResetWait(int unixSeconds) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var remain = unixSeconds - now;
    if (remain < 0) remain = 0;
    final days = remain ~/ 86400;
    final hours = (remain % 86400) ~/ 3600;
    final minutes = (remain % 3600) ~/ 60;
    if (days > 0) return '${days}d ${hours}h';
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes}m';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = _state;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.privacyTwoStepVerification),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: CupertinoActivityIndicatorProxy())
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xxl,
                          14,
                          AppSpacing.xxl,
                          32,
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                            child: Text(
                              AppStrings.t(
                                state?.hasPassword == true
                                    ? AppStringKeys.twoStepEnabledHelp
                                    : AppStringKeys.twoStepDisabledHelp,
                              ),
                              style: AppTextStyle.callout(
                                c.textSecondary,
                              ).copyWith(height: 1.35),
                            ),
                          ),
                          if (state?.hasPendingReset == true) ...[
                            SettingsCard(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    14,
                                    16,
                                    14,
                                  ),
                                  child: Text(
                                    AppStrings.t(
                                      AppStringKeys.twoStepResetPasswordPending,
                                      {
                                        'value1': _formatResetWait(
                                          state!.pendingResetDate,
                                        ),
                                      },
                                    ),
                                    style: AppTextStyle.body(
                                      c.textPrimary,
                                    ).copyWith(height: 1.35),
                                  ),
                                ),
                                const InsetDivider(leadingInset: 16),
                                SettingsRow(
                                  title:
                                      AppStringKeys.twoStepCancelPasswordReset,
                                  onTap: _busy ? null : _cancelPasswordReset,
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                          ],
                          if (state?.hasPassword != true)
                            SettingsCard.rows(
                              children: [
                                SettingsRow(
                                  title: AppStringKeys.twoStepSetPassword,
                                  leading: Icon(
                                    HeroAppIcons.lock.data,
                                    size: 20,
                                    color: context.colors.action,
                                  ),
                                  onTap: _busy ? null : _startCreate,
                                ),
                              ],
                            )
                          else ...[
                            SettingsCard.rows(
                              children: [
                                SettingsRow(
                                  title: AppStringKeys.twoStepChangePassword,
                                  leading: Icon(
                                    HeroAppIcons.key.data,
                                    size: 20,
                                    color: context.colors.action,
                                  ),
                                  onTap: _busy ? null : _changePassword,
                                ),
                                const InsetDivider(leadingInset: 48),
                                SettingsRow(
                                  title: AppStringKeys.twoStepDisablePassword,
                                  leading: Icon(
                                    HeroAppIcons.lock.data,
                                    size: 20,
                                    color: context.colors.danger,
                                  ),
                                  onTap: _busy ? null : _disablePassword,
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            SettingsCard.rows(
                              children: [
                                SettingsRow(
                                  title: state!.hasPendingEmailCode
                                      ? AppStringKeys.twoStepEmailPending
                                      : state.hasRecoveryEmail
                                      ? AppStringKeys.twoStepChangeEmail
                                      : AppStringKeys.twoStepRecoveryEmailTitle,
                                  value: state.hasPendingEmailCode
                                      ? (state.emailPattern ?? '')
                                      : state.hasRecoveryEmail
                                      ? AppStringKeys.twoStepEmailOnFile
                                      : '',
                                  leading: Icon(
                                    HeroAppIcons.at.data,
                                    size: 20,
                                    color: context.colors.action,
                                  ),
                                  onTap: _busy ? null : _manageEmail,
                                ),
                                if (state.passwordHint.isNotEmpty) ...[
                                  const InsetDivider(leadingInset: 48),
                                  SettingsRow(
                                    title: AppStringKeys.twoStepHint,
                                    value: state.passwordHint,
                                    showChevron: false,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 14),
                            SettingsCard.rows(
                              children: [
                                SettingsRow(
                                  title: AppStringKeys.twoStepForgotPassword,
                                  onTap: _busy ? null : _forgotPassword,
                                ),
                                if (!state.hasRecoveryEmail &&
                                    !state.hasPendingEmailCode) ...[
                                  const InsetDivider(leadingInset: 16),
                                  SettingsRow(
                                    title: AppStringKeys.twoStepResetPassword,
                                    onTap: _busy ? null : _forgotPassword,
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lightweight activity indicator without importing cupertino at call sites.
class CupertinoActivityIndicatorProxy extends StatelessWidget {
  const CupertinoActivityIndicatorProxy({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 28,
      height: 28,
      child: CircularProgressIndicator(strokeWidth: 2.5),
    );
  }
}

// ---------------------------------------------------------------------------
// Wizard / sub-pages
// ---------------------------------------------------------------------------

typedef _SetPasswordFn =
    Future<void> Function(String oldPassword, String newPassword, String hint);

class _TwoStepPasswordWizard extends StatefulWidget {
  const _TwoStepPasswordWizard({
    required this.titleKey,
    required this.requireCurrent,
    required this.onComplete,
    this.changeMode = false,
    this.setPassword,
  });

  final String titleKey;
  final bool requireCurrent;
  final Future<void> Function(String password, String hint, String? email)
  onComplete;
  final bool changeMode;
  final _SetPasswordFn? setPassword;

  @override
  State<_TwoStepPasswordWizard> createState() => _TwoStepPasswordWizardState();
}

class _TwoStepPasswordWizardState extends State<_TwoStepPasswordWizard> {
  final _current = ObscuringController();
  final _password = ObscuringController();
  final _confirm = ObscuringController();
  final _hint = TextEditingController();
  int _step = 0;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    _hint.dispose();
    super.dispose();
  }

  Future<void> _nextFromPassword() async {
    final p = _password.text;
    if (p.isEmpty) return;
    if (widget.requireCurrent && _current.text.isEmpty) return;
    setState(() => _step = 1);
  }

  Future<void> _nextFromConfirm() async {
    if (_confirm.text != _password.text) {
      showToast(context, AppStringKeys.twoStepPasswordsDoNotMatch);
      return;
    }
    setState(() => _step = 2);
  }

  Future<void> _finish({String? email, required bool skippedEmail}) async {
    setState(() => _busy = true);
    try {
      if (widget.changeMode && widget.setPassword != null) {
        await widget.setPassword!(
          _current.text,
          _password.text,
          _hint.text.trim(),
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }
      await widget.onComplete(
        _password.text,
        _hint.text.trim(),
        skippedEmail ? null : email,
      );
      if (!mounted) return;
      // If TDLib left a pending email code, open verification before popping.
      final state = await TdClient.shared.query({'@type': 'getPasswordState'});
      final parsed = _PasswordState.fromJson(state);
      if (!mounted) return;
      if (parsed.hasPendingEmailCode) {
        await NavoRouter.pushPage<void>(
          context,
          _TwoStepEmailCodePage(
            pattern: parsed.emailPattern ?? email ?? '',
            codeLength: parsed.codeLength,
          ),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(_password.text);
    } catch (e) {
      if (!mounted) return;
      // Email may need confirmation even when setPassword errors.
      if (e is TdError &&
          e.message.toUpperCase().contains('EMAIL_UNCONFIRMED')) {
        try {
          final state = await TdClient.shared.query({
            '@type': 'getPasswordState',
          });
          final parsed = _PasswordState.fromJson(state);
          if (mounted && parsed.hasPendingEmailCode) {
            await NavoRouter.pushPage<void>(
              context,
              _TwoStepEmailCodePage(
                pattern: parsed.emailPattern ?? email ?? '',
                codeLength: parsed.codeLength,
              ),
            );
            if (mounted) Navigator.of(context).pop(_password.text);
            return;
          }
        } catch (_) {}
      }
      if (!mounted) return;
      final msg = e is TdError ? e.message : e.toString();
      showToast(context, msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _afterHint() async {
    if (widget.changeMode) {
      await _finish(skippedEmail: true);
      return;
    }
    await _openEmailStep();
  }

  Future<void> _openEmailStep() async {
    final email = await NavoRouter.pushPage<String?>(
      context,
      const _TwoStepEmailInputPage(showSkip: true),
    );
    if (!mounted) return;
    if (email == null) {
      // User backed out of email page without skip/save.
      return;
    }
    if (email.isEmpty) {
      await _finish(skippedEmail: true);
    } else {
      await _finish(email: email, skippedEmail: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    late final String title;
    late final String help;
    late final Widget body;
    VoidCallback? onNext;
    String nextLabel = AppStringKeys.twoStepNext;

    switch (_step) {
      case 0:
        title = AppStrings.t(widget.titleKey);
        help = AppStrings.t(AppStringKeys.twoStepEnterPassword);
        body = Column(
          children: [
            if (widget.requireCurrent) ...[
              PillInputField(
                systemImage: HeroAppIcons.lock.data,
                placeholder: AppStrings.t(AppStringKeys.twoStepCurrentPassword),
                controller: _current,
                secure: true,
                autofocus: true,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
            ],
            PillInputField(
              systemImage: HeroAppIcons.key.data,
              placeholder: AppStrings.t(
                widget.requireCurrent
                    ? AppStringKeys.twoStepNewPassword
                    : AppStringKeys.twoStepEnterPassword,
              ),
              controller: _password,
              secure: true,
              autofocus: !widget.requireCurrent,
              onChanged: (_) => setState(() {}),
            ),
          ],
        );
        onNext =
            (_password.text.isNotEmpty &&
                (!widget.requireCurrent || _current.text.isNotEmpty))
            ? _nextFromPassword
            : null;
      case 1:
        title = AppStrings.t(AppStringKeys.twoStepReEnterPassword);
        help = AppStrings.t(AppStringKeys.twoStepReEnterPassword);
        body = PillInputField(
          systemImage: HeroAppIcons.lock.data,
          placeholder: AppStrings.t(AppStringKeys.twoStepReEnterPassword),
          controller: _confirm,
          secure: true,
          autofocus: true,
          onChanged: (_) => setState(() {}),
        );
        onNext = _confirm.text.isNotEmpty ? _nextFromConfirm : null;
      case 2:
        title = AppStrings.t(AppStringKeys.twoStepPasswordHintTitle);
        help = AppStrings.t(AppStringKeys.twoStepPasswordHintHelp);
        body = PillInputField(
          systemImage: HeroAppIcons.pen.data,
          placeholder: AppStrings.t(
            AppStringKeys.twoStepPasswordHintPlaceholder,
          ),
          controller: _hint,
          autofocus: true,
          onChanged: (_) => setState(() {}),
        );
        onNext = _busy ? null : _afterHint;
        nextLabel = widget.changeMode
            ? AppStringKeys.twoStepDone
            : AppStringKeys.twoStepNext;
        break;
      default:
        title = AppStrings.t(widget.titleKey);
        help = '';
        body = const SizedBox.shrink();
        onNext = null;
    }

    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: title,
              trailing: _busy
                  ? const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onNext,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          AppStrings.t(nextLabel),
                          style: AppTextStyle.bodyLarge(
                            onNext == null
                                ? c.textTertiary
                                : context.colors.action,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                  children: [
                    Text(
                      help,
                      style: AppTextStyle.callout(
                        c.textSecondary,
                      ).copyWith(height: 1.35),
                    ),
                    const SizedBox(height: 20),
                    body,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TwoStepSinglePasswordPage extends StatefulWidget {
  const _TwoStepSinglePasswordPage({
    required this.titleKey,
    required this.fieldKey,
  });

  final String titleKey;
  final String fieldKey;

  @override
  State<_TwoStepSinglePasswordPage> createState() =>
      _TwoStepSinglePasswordPageState();
}

class _TwoStepSinglePasswordPageState
    extends State<_TwoStepSinglePasswordPage> {
  final _password = ObscuringController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_password.text.isEmpty) return;
    Navigator.of(context).pop(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(widget.titleKey),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _password.text.isEmpty ? null : _submit,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    AppStrings.t(AppStringKeys.twoStepNext),
                    style: AppTextStyle.bodyLarge(
                      _password.text.isEmpty
                          ? c.textTertiary
                          : context.colors.action,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
              child: PillInputField(
                systemImage: HeroAppIcons.lock.data,
                placeholder: AppStrings.t(widget.fieldKey),
                controller: _password,
                secure: true,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TwoStepEmailInputPage extends StatefulWidget {
  const _TwoStepEmailInputPage({this.initial = '', this.showSkip = true});

  final String initial;
  final bool showSkip;

  @override
  State<_TwoStepEmailInputPage> createState() => _TwoStepEmailInputPageState();
}

class _TwoStepEmailInputPageState extends State<_TwoStepEmailInputPage> {
  late final TextEditingController _email = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _skip() async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.twoStepSkipEmailWarningTitle,
      message: AppStringKeys.twoStepSkipEmailWarning,
      confirmText: AppStringKeys.twoStepSkipEmail,
      destructive: true,
    );
    if (!ok || !mounted) return;
    Navigator.of(context).pop('');
  }

  void _save() {
    final v = _email.text.trim();
    if (v.isEmpty) return;
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.twoStepRecoveryEmailTitle),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.showSkip)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _skip,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          AppStrings.t(AppStringKeys.twoStepSkipEmail),
                          style: AppTextStyle.bodyLarge(c.textSecondary),
                        ),
                      ),
                    ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _email.text.trim().isEmpty ? null : _save,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        AppStrings.t(AppStringKeys.twoStepNext),
                        style: AppTextStyle.bodyLarge(
                          _email.text.trim().isEmpty
                              ? c.textTertiary
                              : context.colors.action,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                  children: [
                    Text(
                      AppStrings.t(AppStringKeys.twoStepRecoveryEmailHelp),
                      style: AppTextStyle.callout(
                        c.textSecondary,
                      ).copyWith(height: 1.35),
                    ),
                    const SizedBox(height: 20),
                    PillInputField(
                      systemImage: HeroAppIcons.at.data,
                      placeholder: AppStrings.t(
                        AppStringKeys.twoStepRecoveryEmailPlaceholder,
                      ),
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _save(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TwoStepEmailCodePage extends StatefulWidget {
  const _TwoStepEmailCodePage({
    required this.pattern,
    required this.codeLength,
  });

  final String pattern;
  final int codeLength;

  @override
  State<_TwoStepEmailCodePage> createState() => _TwoStepEmailCodePageState();
}

class _TwoStepEmailCodePageState extends State<_TwoStepEmailCodePage> {
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (code.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await TdClient.shared.query({
        '@type': 'checkRecoveryEmailAddressCode',
        'code': code,
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        showToast(context, e is TdError ? e.message : e.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    setState(() => _busy = true);
    try {
      await TdClient.shared.query({'@type': 'resendRecoveryEmailAddressCode'});
    } catch (e) {
      if (mounted) {
        showToast(context, e is TdError ? e.message : e.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    setState(() => _busy = true);
    try {
      await TdClient.shared.query({
        '@type': 'cancelRecoveryEmailAddressVerification',
      });
      if (mounted) Navigator.of(context).pop(false);
    } catch (e) {
      if (mounted) {
        showToast(context, e is TdError ? e.message : e.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.twoStepEmailCodeTitle),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _busy ? null : _submit,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    AppStrings.t(AppStringKeys.twoStepDone),
                    style: AppTextStyle.bodyLarge(
                      context.colors.action,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                  children: [
                    Text(
                      AppStrings.t(AppStringKeys.twoStepEmailCodeHelp, {
                        'value1': widget.pattern,
                      }),
                      style: AppTextStyle.callout(
                        c.textSecondary,
                      ).copyWith(height: 1.35),
                    ),
                    const SizedBox(height: 20),
                    PillInputField(
                      systemImage: HeroAppIcons.key.data,
                      placeholder: AppStrings.t(
                        AppStringKeys.loginVerificationCode,
                      ),
                      controller: _code,
                      keyboardType: TextInputType.number,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: _busy ? null : _resend,
                      child: Text(
                        AppStrings.t(AppStringKeys.twoStepResendCode),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _cancel,
                      child: Text(
                        AppStrings.t(
                          AppStringKeys.twoStepCancelEmailVerification,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TwoStepRecoverPasswordPage extends StatefulWidget {
  const _TwoStepRecoverPasswordPage({
    required this.pattern,
    required this.codeLength,
  });

  final String pattern;
  final int codeLength;

  @override
  State<_TwoStepRecoverPasswordPage> createState() =>
      _TwoStepRecoverPasswordPageState();
}

class _TwoStepRecoverPasswordPageState
    extends State<_TwoStepRecoverPasswordPage> {
  final _code = TextEditingController();
  final _password = ObscuringController();
  final _confirm = ObscuringController();
  final _hint = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    _hint.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    final password = _password.text;
    if (code.isEmpty || password.isEmpty || _busy) return;
    if (password != _confirm.text) {
      showToast(context, AppStringKeys.twoStepPasswordsDoNotMatch);
      return;
    }
    setState(() => _busy = true);
    try {
      await TdClient.shared.query({
        '@type': 'checkPasswordRecoveryCode',
        'recovery_code': code,
      });
      await TdClient.shared.query({
        '@type': 'recoverPassword',
        'recovery_code': code,
        'new_password': password,
        'new_hint': _hint.text.trim(),
      });
      if (mounted) {
        showToast(context, AppStringKeys.twoStepPasswordChanged);
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        showToast(context, e is TdError ? e.message : e.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.twoStepRecoveryCodeTitle),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _busy ? null : _submit,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    AppStrings.t(AppStringKeys.twoStepDone),
                    style: AppTextStyle.bodyLarge(
                      context.colors.action,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                  children: [
                    Text(
                      AppStrings.t(AppStringKeys.twoStepRecoveryCodeHelp, {
                        'value1': widget.pattern,
                      }),
                      style: AppTextStyle.callout(
                        c.textSecondary,
                      ).copyWith(height: 1.35),
                    ),
                    const SizedBox(height: 20),
                    PillInputField(
                      systemImage: HeroAppIcons.key.data,
                      placeholder: AppStrings.t(
                        AppStringKeys.loginVerificationCode,
                      ),
                      controller: _code,
                      keyboardType: TextInputType.text,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    PillInputField(
                      systemImage: HeroAppIcons.lock.data,
                      placeholder: AppStrings.t(
                        AppStringKeys.twoStepRecoveryNewPassword,
                      ),
                      controller: _password,
                      secure: true,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    PillInputField(
                      systemImage: HeroAppIcons.lock.data,
                      placeholder: AppStrings.t(
                        AppStringKeys.twoStepReEnterPassword,
                      ),
                      controller: _confirm,
                      secure: true,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    PillInputField(
                      systemImage: HeroAppIcons.pen.data,
                      placeholder: AppStrings.t(
                        AppStringKeys.twoStepPasswordHintPlaceholder,
                      ),
                      controller: _hint,
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
