//
//  login_view.dart
//
//  Reference-styled multi-step login that adapts to AuthManager.step:
//  phone → code → password → (registration). Port of the Swift `LoginView`.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:dlibphonenumber/dlibphonenumber.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/modern_ui.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/pill_input_field.dart';
import '../components/toast.dart';
import '../settings/proxy_config.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'account_backup_service.dart';
import 'account_store.dart';
import 'auth_manager.dart';
import 'country_picker.dart';
import 'terms_sheet.dart';

class LoginView extends StatefulWidget {
  const LoginView({super.key});

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  static const _resendCooldown = Duration(seconds: 60);
  static const _qrLinkTimeout = Duration(seconds: 15);

  final _phone = TextEditingController(text: '+');
  final _code = TextEditingController();
  final _email = TextEditingController();
  final _password = ObscuringController();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  Timer? _resendTimer;
  Timer? _qrLinkTimer;
  DateTime? _resendAvailableAt;
  int _resendRemainingSeconds = 0;
  ProxyConfig? _proxy;
  int _restorableBackupCount = 0;
  bool _openingProxy = false;
  bool _openingAccountRestore = false;
  bool _iCloudSupported = false;
  bool _iCloudBackupRequested = true;
  bool _cloudChoiceConfigured = false;

  // When true, show the phone-number step even though TDLib is still at a later
  // auth state — lets the user back out of code / 2FA to fix the number.
  bool _forcePhone = false;
  // Set when the user submits a phone number while [_forcePhone] is active, so
  // we only clear the overlay after TDLib advances (or reports an error).
  bool _awaitingPhoneAdvance = false;
  // Restoring the last submitted number is only a startup convenience. Once the
  // user edits the field, rebuilds must never replace their in-progress value.
  bool _phoneWasEdited = false;

  String get _phoneDigits => _phone.text.replaceAll(RegExp(r'[^0-9]'), '');
  Country? get _detectedCountry => Country.match(_phoneDigits);

  @override
  void initState() {
    super.initState();
    _loadProxy();
    if (AccountBackupService.isPlatformSupported) {
      unawaited(_loadRestorableBackupCount());
    }
    if (AccountBackupService.isICloudPlatformSupported) {
      unawaited(_loadICloudSupport());
    }
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _qrLinkTimer?.cancel();
    for (final c in [_phone, _code, _email, _password, _firstName, _lastName]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadProxy() async {
    final proxy = await ProxyConfig.load();
    if (mounted) setState(() => _proxy = proxy);
  }

  Future<void> _loadRestorableBackupCount() async {
    try {
      final backups = await AccountBackupService.shared.listRestorableBackups();
      if (mounted) setState(() => _restorableBackupCount = backups.length);
    } catch (_) {
      if (mounted) setState(() => _restorableBackupCount = 0);
    }
  }

  Future<void> _loadICloudSupport() async {
    final supported = await AccountBackupService.shared.isICloudSupported;
    if (mounted) setState(() => _iCloudSupported = supported);
  }

  /// Formats the input as `+<cc> <national groups>` via libphonenumber's
  /// as-you-type formatter (country-specific grouping). Re-runs from scratch on
  /// each change so paste/delete reformat correctly.
  static String _formatAsYouType(String input) {
    final digits = input.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '+';
    try {
      final formatter = PhoneNumberUtil.instance.getAsYouTypeFormatter('US');
      var out = formatter.inputDigit('+');
      for (final ch in digits.split('')) {
        out = formatter.inputDigit(ch);
      }
      return out.trim();
    } catch (_) {
      return '+$digits';
    }
  }

  void _selectCountry(Country country) {
    final digits = _phoneDigits;
    final current = _detectedCountry;
    final national = current != null
        ? digits.substring(current.dial.length)
        : '';
    setState(() {
      _phoneWasEdited = true;
      _phone.text = _formatAsYouType('+${country.dial}$national');
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthManager>();
    final accounts = context.watch<AccountStore>();
    final c = context.colors;
    _maybeRecoverClosedAuth(auth);
    _syncForcePhone(auth);
    _maybeOpenProxyGuide(auth);
    _syncQrLinkTimeout(auth);
    _syncICloudLoginChoice(auth);
    final beyondPhone =
        auth.step is AuthWaitPremiumPurchase ||
        auth.step is AuthWaitCode ||
        auth.step is AuthWaitQrCode ||
        auth.step is AuthWaitEmailAddress ||
        auth.step is AuthWaitEmailCode ||
        auth.step is AuthWaitPassword ||
        auth.step is AuthWaitRegistration;
    // True when the phone-entry step is on screen (the natural state, or because
    // the user chose to re-enter the number).
    final showingPhone = _forcePhone || auth.step is AuthWaitPhoneNumber;
    _syncResendCountdown(auth);
    // A back affordance is useful once past the phone step, or whenever another
    // account exists to switch to.
    final canGoBack =
        (beyondPhone && !_forcePhone) ||
        TdClient.shared.configuredSlots.length > 1;
    final backToPhoneOnly =
        !_forcePhone &&
        (auth.step is AuthWaitQrCode || auth.step is AuthWaitPremiumPurchase);
    return PopScope(
      canPop: !backToPhoneOnly,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && backToPhoneOnly) {
          _showPhoneEntry();
        }
      },
      child: Scaffold(
        backgroundColor: opaqueSurfaceColor(context),
        body: ChatWallpaperLayer(
          child: Stack(
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(
                      24,
                      MediaQuery.paddingOf(context).top + 56,
                      24,
                      16,
                    ),
                    child: Column(
                      children: [
                        _header(),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _stepFor(auth, accounts),
                            // Network failures use a toast + auto-open proxy list
                            // instead of inline error / rescue button.
                            if (auth.errorMessage != null &&
                                !auth.isLikelyNetworkFailure) ...[
                              const SizedBox(height: 18),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  auth.errorMessage!,
                                  style: AppTextStyle.footnote(
                                    context.colors.danger,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        _termsFooter(),
                      ],
                    ),
                  ),
                ),
              ),
              if (canGoBack)
                Positioned(
                  top: MediaQuery.of(context).padding.top + 6,
                  left: 6,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // QR back returns to the phone-number form. Aborting an
                    // add-account at the phone step has nothing to re-enter, so
                    // go straight back to the previous account.
                    onTap: () => backToPhoneOnly
                        ? _showPhoneEntry()
                        : accounts.hasPendingAdd && showingPhone
                        ? accounts.cancelAddAccount(auth)
                        : _showBackOptions(auth),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: AppIcon(
                        HeroAppIcons.back(context),
                        size: 26,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ),
              Positioned(
                top: MediaQuery.of(context).padding.top + 6,
                right: 6,
                child: _topRightActions(auth, showingPhone),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _termsFooter() {
    final c = context.colors;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(24, 0, 24, 14),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showTelegramTermsSheet(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            AppStrings.t(AppStringKeys.loginTermsButton),
            textAlign: TextAlign.center,
            style: AppTextStyle.callout(
              c.textSecondary,
              weight: AppTextWeight.semibold,
            ).copyWith(decoration: TextDecoration.none),
          ),
        ),
      ),
    );
  }

  /// Back affordance for QR / code / 2FA / registration steps: re-enter the
  /// phone number, abort an add-account back to the previous account, or switch
  /// to another configured account.
  Future<void> _showBackOptions(AuthManager auth) async {
    final accounts = context.read<AccountStore>();
    final showReenter =
        !_forcePhone &&
        (auth.step is AuthWaitQrCode ||
            auth.step is AuthWaitCode ||
            auth.step is AuthWaitEmailAddress ||
            auth.step is AuthWaitEmailCode ||
            auth.step is AuthWaitPassword ||
            auth.step is AuthWaitRegistration);
    final pendingAdd = accounts.hasPendingAdd;
    final returnName = accounts.returnAccountName;
    final others = TdClient.shared.configuredSlots
        .where((s) => s != TdClient.shared.activeSlot)
        .toList();
    final action = await showNavoGlassActionSheet<String>(
      context: context,
      actions: [
        if (showReenter)
          const NavoGlassAction(
            label: AppStringKeys.loginReenterPhoneNumber,
            value: 'reenter',
          ),
        if (pendingAdd)
          NavoGlassAction(
            label: returnName != null
                ? AppStrings.t(AppStringKeys.loginBackToAccount, {
                    'value1': returnName,
                  })
                : AppStringKeys.loginBackToPreviousAccount,
            value: 'cancelAdd',
          )
        else if (others.isNotEmpty)
          const NavoGlassAction(
            label: AppStringKeys.loginSwitchAccount,
            value: 'switch',
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'reenter':
        _showPhoneEntry();
      case 'cancelAdd':
        accounts.cancelAddAccount(auth);
        if (mounted) setState(() => _forcePhone = false);
      case 'switch':
        accounts.switchTo(others.first, auth);
        if (mounted) setState(() => _forcePhone = false);
    }
  }

  void _showPhoneEntry() {
    final auth = context.read<AuthManager>();
    final accounts = context.read<AccountStore>();
    _code.clear();
    _password.clear();
    _stopResendCountdown();
    final needsOverlay = accounts.resetActiveLoginToPhone(auth);
    setState(() {
      _forcePhone = needsOverlay;
      _awaitingPhoneAdvance = false;
    });
  }

  /// Recreates a usable login client when TDLib reports [AuthClosed].
  void _maybeRecoverClosedAuth(AuthManager auth) {
    if (auth.step is! AuthClosed || TdClient.shared.isShuttingDown) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = context.read<AuthManager>();
      if (current.step is! AuthClosed || TdClient.shared.isShuttingDown) return;
      context.read<AccountStore>().recoverUnexpectedlyClosedAccount(current);
      if (_forcePhone || _awaitingPhoneAdvance) {
        setState(() {
          _forcePhone = false;
          _awaitingPhoneAdvance = false;
        });
      }
    });
  }

  /// Clears [_forcePhone] only after a phone submit advances TDLib, or when the
  /// client was reset to a real [AuthWaitPhoneNumber].
  void _syncForcePhone(AuthManager auth) {
    if (!_forcePhone) return;
    if (auth.step is AuthWaitPhoneNumber && !auth.isWorking) {
      _scheduleClearForcePhone();
      return;
    }
    if (!_awaitingPhoneAdvance || auth.isWorking) return;
    if (auth.errorMessage != null) {
      // Stay on the phone form so the user can fix the number.
      _awaitingPhoneAdvance = false;
      return;
    }
    if (auth.step is AuthWaitPremiumPurchase ||
        auth.step is AuthWaitCode ||
        auth.step is AuthWaitEmailAddress ||
        auth.step is AuthWaitEmailCode ||
        auth.step is AuthWaitPassword ||
        auth.step is AuthWaitRegistration ||
        auth.step is AuthWaitQrCode ||
        auth.step is AuthReady) {
      _awaitingPhoneAdvance = false;
      _scheduleClearForcePhone();
    }
  }

  void _scheduleClearForcePhone() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_forcePhone) return;
      setState(() {
        _forcePhone = false;
        _awaitingPhoneAdvance = false;
      });
    });
  }

  Widget _stepFor(AuthManager auth, AccountStore accounts) {
    if (_forcePhone) return _phoneStep(auth);
    return switch (auth.step) {
      AuthMissingCredentials() => _credentialsNotice(auth),
      AuthWaitQrCode(:final link) =>
        accounts.isActiveSessionReplacementPending
            ? _freshSessionWaitingStep()
            : _qrCodeStep(auth, link),
      AuthWaitPremiumPurchase purchase => _storeRequiredStep(auth, purchase),
      AuthWaitCode(:final info) => _codeStep(auth, info),
      AuthWaitEmailAddress() => _emailAddressStep(auth),
      AuthWaitEmailCode(
        :final emailPattern,
        :final codeLength,
        :final resetState,
        :final resetInSeconds,
      ) =>
        _emailCodeStep(
          auth,
          emailPattern,
          codeLength,
          resetState,
          resetInSeconds,
        ),
      AuthWaitPassword(:final hint) => _passwordStep(auth, hint),
      AuthWaitRegistration() => _registrationStep(auth),
      AuthFinalizingLogin(:final errorMessage) => _loginFinalizingStep(
        errorMessage,
      ),
      _ => _phoneStep(auth),
    };
  }

  void _syncICloudLoginChoice(AuthManager auth) {
    final interactive =
        auth.step is AuthWaitQrCode ||
        auth.step is AuthWaitCode ||
        auth.step is AuthWaitEmailAddress ||
        auth.step is AuthWaitEmailCode ||
        auth.step is AuthWaitPassword ||
        auth.step is AuthWaitRegistration;
    if (!_iCloudSupported || !interactive) return;
    if (!_cloudChoiceConfigured) _cloudChoiceConfigured = true;
    auth.configureICloudBackupForLogin(_iCloudBackupRequested);
  }

  Widget _header() {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(
        top: MediaQuery.sizeOf(context).height < 620 ? 4 : 32,
        bottom: 28,
      ),
      child: Column(
        children: [
          const NavoReveal(child: NavoLogo()),
          const SizedBox(height: AppSpacing.xl),
          NavoWordmark(
            color: c.textPrimary,
            fontSize: AppTextSize.largeDisplay + 2,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            AppStrings.t(AppStringKeys.loginTelegramAccountTitle),
            style: AppTextStyle.body(c.textSecondary),
          ),
        ],
      ),
    );
  }

  // MARK: Steps

  /// After LoginView rebuild (splash / slot switch), refill from last attempt.
  void _restorePhoneFromAuth(AuthManager auth) {
    if (_phoneWasEdited) return;
    final saved = auth.lastPhoneNumber?.trim();
    if (saved == null || saved.isEmpty) return;
    if (_phoneDigits.length >= 7) return;
    final formatted = _formatAsYouType(saved);
    if (_phone.text == formatted) return;
    _phone.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  Widget _phoneStep(AuthManager auth) {
    _restorePhoneFromAuth(auth);
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        glassSurface(
          semantic: GlassSemantic.control,
          showShadow: true,
          height: 60,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: Row(
            children: [
              GestureDetector(
                onTap: _showCountrySheet,
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Center(
                    child: _detectedCountry != null
                        ? Text(
                            _detectedCountry!.flag,
                            style: AppTextStyle.display(
                              c.textPrimary,
                            ).copyWith(fontSize: 30),
                          )
                        : AppIcon(
                            HeroAppIcons.globe,
                            size: 26,
                            color: c.textTertiary,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  style: AppTextStyle.display(c.textPrimary),
                  decoration: InputDecoration(
                    hintText: AppStrings.t(
                      AppStringKeys.loginPhoneNumberWithCountryCode,
                    ),
                    border: InputBorder.none,
                  ),
                  onChanged: (v) {
                    _phoneWasEdited = true;
                    final formatted = _formatAsYouType(v);
                    if (formatted != v) {
                      _phone.value = TextEditingValue(
                        text: formatted,
                        selection: TextSelection.collapsed(
                          offset: formatted.length,
                        ),
                      );
                    }
                    setState(() {});
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _primaryButton(
          auth,
          AppStrings.t(AppStringKeys.loginGetVerificationCode),
          _phoneDigits.length >= 7,
          () {
            auth.allowAutoProxyGuideAgain();
            if (_forcePhone) _awaitingPhoneAdvance = true;
            auth.submitPhone('+$_phoneDigits');
          },
        ),
        const SizedBox(height: 20),
        Text(
          AppStrings.t(AppStringKeys.loginCodeWillBeSentToNumber),
          textAlign: TextAlign.center,
          style: AppTextStyle.footnote(c.textSecondary),
        ),
      ],
    );
  }

  Widget _topRightActions(AuthManager auth, bool showingPhone) {
    // TDLib accepts requestQrCodeAuthentication from WaitPhoneNumber and from
    // soft-reentry states (WaitCode / WaitPassword / WaitRegistration), so keep
    // the button visible on the phone overlay after backing out of the code step.
    final canRequestQr =
        showingPhone &&
        (auth.step is AuthWaitPhoneNumber || auth.canSoftReenterPhone);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canRequestQr)
          _loginIconButton(
            icon: HeroAppIcons.qrcode,
            tooltip: AppStrings.t(AppStringKeys.loginWithQrCode),
            enabled: !auth.isWorking,
            onTap: () => _requestQrLogin(auth),
          ),
        if (showingPhone && AccountBackupService.isPlatformSupported)
          _loginIconButton(
            icon: HeroAppIcons.key,
            tooltip: AppStrings.t(AppStringKeys.accountBackupRestoreAccount),
            enabled: !auth.isWorking,
            badgeCount: _restorableBackupCount,
            onTap: _openAccountRestore,
          ),
        _proxyIconButton(),
      ],
    );
  }

  Widget _loginIconButton({
    required AppIconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {
    final c = context.colors;
    final badgeText = badgeCount > 99 ? '99+' : '$badgeCount';
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AppIcon(
                icon,
                size: 25,
                color: enabled ? c.textPrimary : c.textTertiary,
              ),
              if (badgeCount > 0)
                Positioned(
                  right: -8,
                  top: -7,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 16,
                      minHeight: 16,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: context.colors.danger,
                      borderRadius: BorderRadius.circular(AppRadius.small),
                      border: Border.all(color: c.background, width: 1.2),
                    ),
                    child: Text(
                      badgeText,
                      style: AppTextStyle.tiny(
                        const Color(0xFFFFFFFF),
                        weight: AppTextWeight.bold,
                      ).copyWith(height: 1, decoration: TextDecoration.none),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _requestQrLogin(AuthManager auth) {
    // When the phone form is an overlay on WaitCode/etc., mark advance so
    // _syncForcePhone clears _forcePhone once TDLib moves to AuthWaitQrCode.
    if (_forcePhone) {
      setState(() => _awaitingPhoneAdvance = true);
    }
    auth.allowAutoProxyGuideAgain();
    auth.requestQrLogin();
  }

  Future<void> _openAccountRestore() async {
    // Keep the guard until the route closes. Rapid activation during the push
    // transition must not stack two identical recovery pages.
    if (_openingAccountRestore) return;
    _openingAccountRestore = true;
    try {
      final backToPhone = await const LoginAccountRestoreRouteData().push<bool>(
        context,
      );
      if (mounted) unawaited(_loadRestorableBackupCount());
      if (backToPhone == true && mounted) {
        _showPhoneEntry();
      }
    } finally {
      _openingAccountRestore = false;
    }
  }

  Widget _proxyIconButton() {
    final c = context.colors;
    final enabled = _proxy?.isUsable ?? false;
    final auth = context.read<AuthManager>();
    final retryOnReturn =
        auth.isLikelyNetworkFailure && auth.lastFailedAction != null;
    return Tooltip(
      message: AppStrings.t(AppStringKeys.proxyTitle),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_openProxySetup(retryAuth: retryOnReturn)),
        onLongPress: enabled ? _disableProxy : null,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AppIcon(
                HeroAppIcons.globe,
                size: 25,
                color: enabled ? context.colors.action : c.textPrimary,
              ),
              if (enabled)
                Positioned(
                  right: -2,
                  top: -2,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: context.colors.action,
                      shape: BoxShape.circle,
                      border: Border.all(color: c.background, width: 1.2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openProxySetup({
    bool guideFromLogin = false,
    bool retryAuth = false,
  }) async {
    if (_openingProxy) return;
    _openingProxy = true;
    // Ensure the verification-code button is not left spinning under the proxy
    // route (e.g. if a timed-out query is still settling).
    if (mounted) context.read<AuthManager>().cancelPendingAction();
    final fingerprintBefore = _proxy?.fingerprint ?? '';
    try {
      await LoginProxyRouteData(
        guideFromLogin: guideFromLogin,
      ).push<void>(context);
      if (mounted) await _loadProxy();
      if (!mounted || !retryAuth) return;
      final fingerprintAfter = _proxy?.fingerprint ?? '';
      final changed =
          fingerprintAfter.isNotEmpty && fingerprintAfter != fingerprintBefore;
      if (changed) {
        context.read<AuthManager>().retryLastFailedAction();
      } else {
        showToast(
          context,
          AppStringKeys.proxySelectThenRetry,
          visibleFor: const Duration(milliseconds: 2200),
        );
      }
    } finally {
      _openingProxy = false;
    }
  }

  void _maybeOpenProxyGuide(AuthManager auth) {
    if (!auth.consumeProxyGuide()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Stop the "get verification code" spinner before leaving login.
      auth.cancelPendingAction();
      showToast(
        context,
        AppStringKeys.proxyGuideFromLogin,
        visibleFor: const Duration(milliseconds: 2200),
      );
      if (_openingProxy) return;
      unawaited(_openProxySetup(guideFromLogin: true, retryAuth: true));
    });
  }

  void _syncQrLinkTimeout(AuthManager auth) {
    final step = auth.step;
    final waitingEmptyQr =
        step is AuthWaitQrCode && step.link.isEmpty && !auth.isWorking;
    if (!waitingEmptyQr) {
      _qrLinkTimer?.cancel();
      _qrLinkTimer = null;
      return;
    }
    if (_qrLinkTimer != null) return;
    _qrLinkTimer = Timer(_qrLinkTimeout, () {
      _qrLinkTimer = null;
      if (!mounted) return;
      final current = context.read<AuthManager>();
      final currentStep = current.step;
      if (currentStep is AuthWaitQrCode && currentStep.link.isEmpty) {
        current.reportQrLinkTimeout();
      }
    });
  }

  Future<void> _disableProxy() async {
    await ProxyConfig.disable();
    unawaited(TdClient.shared.applySavedProxyToActive());
    await _loadProxy();
  }

  Future<void> _showCountrySheet() async {
    final country = await const LoginCountryRouteData().push<Country>(context);
    if (mounted && country != null) _selectCountry(country);
  }

  Widget _qrCodeStep(AuthManager auth, String link) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          AppStrings.t(AppStringKeys.loginQrCodeTitle),
          textAlign: TextAlign.center,
          style: AppTextStyle.bodyLarge(
            c.textPrimary,
            weight: AppTextWeight.semibold,
          ).copyWith(fontSize: 18),
        ),
        const SizedBox(height: 8),
        Text(
          AppStrings.t(AppStringKeys.loginQrCodeSubtitle),
          textAlign: TextAlign.center,
          style: AppTextStyle.footnote(c.textSecondary),
        ),
        const SizedBox(height: 22),
        Center(
          child: Container(
            width: 244,
            height: 244,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.sheet),
            ),
            child: link.isEmpty
                ? const Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    ),
                  )
                : QrImageView(data: link, backgroundColor: Colors.white),
          ),
        ),
        const SizedBox(height: 18),
        _iCloudBackupChoice(auth),
        if (_iCloudSupported) const SizedBox(height: 14),
        NavoGlassButton(
          width: double.infinity,
          onPressed: auth.isWorking
              ? null
              : () {
                  auth.allowAutoProxyGuideAgain();
                  auth.requestQrLogin();
                },
          child: Text(
            AppStrings.t(AppStringKeys.loginRefreshQrCode),
            style: AppTextStyle.callout(
              auth.isWorking ? c.textTertiary : context.colors.action,
              weight: AppTextWeight.medium,
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: _showPhoneEntry,
          child: Text(
            AppStrings.t(AppStringKeys.loginReenterPhoneNumber),
            style: AppTextStyle.callout(
              context.colors.action,
              weight: AppTextWeight.medium,
            ),
          ),
        ),
      ],
    );
  }

  Widget _freshSessionWaitingStep() {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          AppStrings.t(AppStringKeys.accountBackupFreshSessionWaiting),
          textAlign: TextAlign.center,
          style: AppTextStyle.bodyLarge(
            c.textPrimary,
            weight: AppTextWeight.semibold,
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator.adaptive(
              strokeWidth: 2.4,
              valueColor: AlwaysStoppedAnimation<Color>(context.colors.action),
            ),
          ),
        ),
      ],
    );
  }

  Widget _codeStep(AuthManager auth, AuthCodeInfo info) {
    final c = context.colors;
    final prompt = _codePrompt(info);
    if (auth.isReviewCodePolling) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(prompt, style: AppTextStyle.footnote(c.textSecondary)),
          ),
          const SizedBox(height: 28),
          Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator.adaptive(
                strokeWidth: 2.4,
                valueColor: AlwaysStoppedAnimation<Color>(
                  context.colors.action,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(prompt, style: AppTextStyle.footnote(c.textSecondary)),
        ),
        const SizedBox(height: 16),
        _VerificationCodeInput(
          controller: _code,
          length: info.effectiveLength,
          numericOnly: info.isNumeric,
          enabled: !auth.isWorking,
          onChanged: (value) => _handleCodeChanged(auth, info, value),
        ),
        const SizedBox(height: 16),
        _iCloudBackupChoice(auth),
        if (_iCloudSupported) const SizedBox(height: 16),
        _primaryButton(
          auth,
          AppStrings.t(AppStringKeys.loginSubmit),
          _code.text.isNotEmpty,
          () => auth.submitCode(_code.text),
        ),
        const SizedBox(height: 14),
        _resendCodeAction(
          auth,
          serverTimeout: info.timeout,
          canResend: info.canResend,
        ),
      ],
    );
  }

  Widget _emailAddressStep(AuthManager auth) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            AppStrings.t(AppStringKeys.loginEmailAddressTitle),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          AppStrings.t(AppStringKeys.loginEmailAddressHint),
          style: AppTextStyle.caption(c.textTertiary),
        ),
        const SizedBox(height: 16),
        PillInputField(
          systemImage: HeroAppIcons.at.data,
          placeholder: AppStrings.t(AppStringKeys.loginEmailAddressHint),
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submitEmail(auth),
        ),
        const SizedBox(height: 16),
        _primaryButton(
          auth,
          AppStrings.t(AppStringKeys.loginSubmit),
          _email.text.trim().isNotEmpty,
          () => _submitEmail(auth),
        ),
      ],
    );
  }

  void _submitEmail(AuthManager auth) {
    final email = _email.text.trim();
    if (email.isEmpty || auth.isWorking) return;
    auth.submitEmailAddress(email);
  }

  Widget _emailCodeStep(
    AuthManager auth,
    String emailPattern,
    int codeLength,
    AuthEmailResetState resetState,
    int resetInSeconds,
  ) {
    final c = context.colors;
    final length = codeLength > 0 ? codeLength : 5;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            AppStrings.t(AppStringKeys.loginCodeSentToEmailPattern, {
              'value1': emailPattern.isEmpty ? '***' : emailPattern,
            }),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ),
        const SizedBox(height: 16),
        _VerificationCodeInput(
          controller: _code,
          length: length,
          numericOnly: true,
          enabled: !auth.isWorking,
          onChanged: (value) => _handleEmailCodeChanged(auth, length, value),
        ),
        const SizedBox(height: 16),
        _iCloudBackupChoice(auth),
        if (_iCloudSupported) const SizedBox(height: 16),
        _primaryButton(
          auth,
          AppStrings.t(AppStringKeys.loginSubmit),
          _code.text.isNotEmpty,
          () => auth.submitEmailCode(_code.text),
        ),
        const SizedBox(height: 14),
        _resendCodeAction(auth),
        if (resetState != AuthEmailResetState.none) ...[
          const SizedBox(height: 6),
          _emailResetAction(auth, resetState, resetInSeconds),
        ],
      ],
    );
  }

  void _handleEmailCodeChanged(AuthManager auth, int length, String value) {
    setState(() {});
    final normalized = value.trim();
    if (auth.isWorking || normalized.length != length) return;
    auth.submitEmailCode(normalized);
  }

  Widget _emailResetAction(
    AuthManager auth,
    AuthEmailResetState resetState,
    int resetInSeconds,
  ) {
    final c = context.colors;
    final label = resetState == AuthEmailResetState.pending
        ? AppStrings.t(AppStringKeys.loginEmailResetPending, {
            'value1': '$resetInSeconds',
          })
        : AppStrings.t(AppStringKeys.loginEmailResetToPhone);
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: auth.isWorking ? null : () => auth.resetEmailAddress(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: AppTextStyle.caption(
              c.textSecondary,
              weight: AppTextWeight.medium,
            ),
          ),
        ),
      ),
    );
  }

  void _handleCodeChanged(AuthManager auth, AuthCodeInfo info, String value) {
    setState(() {});
    final normalized = value.trim();
    if (auth.isWorking || normalized.length != info.effectiveLength) return;
    auth.submitCode(normalized);
  }

  String _codePrompt(AuthCodeInfo info) {
    return switch (info.method) {
      AuthCodeDeliveryMethod.telegramMessage => AppStrings.t(
        AppStringKeys.loginCodeSentToTelegramDevices,
      ),
      AuthCodeDeliveryMethod.sms => AppStrings.t(
        AppStringKeys.loginCodeSentBySms,
        {'value1': info.phoneNumber ?? ''},
      ),
      AuthCodeDeliveryMethod.call => AppStrings.t(
        AppStringKeys.loginCodeSentByPhoneCall,
        {'value1': info.phoneNumber ?? ''},
      ),
      AuthCodeDeliveryMethod.flashCall => AppStrings.t(
        AppStringKeys.loginCodeSentByFlashCall,
        {'value1': info.pattern ?? ''},
      ),
      AuthCodeDeliveryMethod.missedCall => AppStrings.t(
        AppStringKeys.loginCodeSentByMissedCall,
        {
          'value1': info.phoneNumberPrefix ?? '',
          'value2': '${info.effectiveLength}',
        },
      ),
      AuthCodeDeliveryMethod.fragment => AppStrings.t(
        AppStringKeys.loginCodeSentByFragment,
      ),
      AuthCodeDeliveryMethod.firebase => AppStrings.t(
        AppStringKeys.loginCodeSentByFirebase,
      ),
      AuthCodeDeliveryMethod.email => AppStrings.t(
        AppStringKeys.loginCodeSentByEmail,
      ),
      AuthCodeDeliveryMethod.unknown => AppStrings.t(
        AppStringKeys.loginCodeSentFallback,
      ),
    };
  }

  void _syncResendCountdown(AuthManager auth) {
    if (_forcePhone ||
        (auth.step is! AuthWaitCode && auth.step is! AuthWaitEmailCode)) {
      _stopResendCountdown();
      return;
    }
    if (_resendAvailableAt == null) {
      final serverSeconds = auth.step is AuthWaitCode
          ? (auth.step as AuthWaitCode).info.timeout
          : null;
      _startResendCountdown(cooldown: _resendCooldownFor(serverSeconds));
    }
  }

  /// 服务器下发的重发冷却优先（与官方客户端一致）；未知/非正数用默认 60s。
  Duration _resendCooldownFor(int? serverSeconds) =>
      (serverSeconds != null && serverSeconds > 0)
      ? Duration(seconds: serverSeconds)
      : _resendCooldown;

  void _startResendCountdown({bool notify = false, Duration? cooldown}) {
    _resendTimer?.cancel();
    _resendAvailableAt = DateTime.now().add(cooldown ?? _resendCooldown);
    _updateResendRemaining(notify: notify);
    _resendTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _updateResendRemaining(notify: true),
    );
  }

  void _stopResendCountdown() {
    _resendTimer?.cancel();
    _resendTimer = null;
    _resendAvailableAt = null;
    _resendRemainingSeconds = 0;
  }

  void _updateResendRemaining({required bool notify}) {
    final availableAt = _resendAvailableAt;
    if (availableAt == null) return;
    final remainingMs = availableAt.difference(DateTime.now()).inMilliseconds;
    final next = remainingMs <= 0 ? 0 : (remainingMs + 999) ~/ 1000;
    if (next == _resendRemainingSeconds) return;
    _resendRemainingSeconds = next;
    if (next == 0) {
      _resendTimer?.cancel();
      _resendTimer = null;
    }
    if (notify && mounted) setState(() {});
  }

  Widget _resendCodeAction(
    AuthManager auth, {
    int? serverTimeout,
    bool canResend = true,
  }) {
    // 服务器没有提供下一种验证码方式时不显示重发（官方一致；
    // 否则 TDLib 会直接报 "Authentication code can't be resend"）。
    if (!canResend) return const SizedBox.shrink();
    final c = context.colors;
    final resendReady = _resendRemainingSeconds == 0 && !auth.isWorking;
    final base = AppStrings.t(AppStringKeys.loginResendVerificationCode);
    final title = _resendRemainingSeconds > 0
        ? '$base (${_resendRemainingSeconds}s)'
        : base;
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: resendReady
            ? () {
                auth.allowAutoProxyGuideAgain();
                auth.resendCode();
                _startResendCountdown(
                  notify: true,
                  cooldown: _resendCooldownFor(serverTimeout),
                );
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            title,
            style: AppTextStyle.callout(
              resendReady ? c.textSecondary : c.textTertiary,
              weight: AppTextWeight.medium,
            ),
          ),
        ),
      ),
    );
  }

  Widget _passwordStep(AuthManager auth, String hint) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hint.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              AppStrings.t(AppStringKeys.loginPasswordHint, {'value1': hint}),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
        const SizedBox(height: 16),
        PillInputField(
          systemImage: HeroAppIcons.lock.data,
          placeholder: AppStrings.t(AppStringKeys.loginTwoStepPassword),
          controller: _password,
          secure: true,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        _iCloudBackupChoice(auth),
        if (_iCloudSupported) const SizedBox(height: 16),
        _primaryButton(
          auth,
          AppStrings.t(AppStringKeys.loginVerify),
          _password.text.isNotEmpty,
          () => auth.submitPassword(_password.text),
        ),
      ],
    );
  }

  Widget _registrationStep(AuthManager auth) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            AppStrings.t(AppStringKeys.loginNewAccountNicknamePrompt),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ),
        const SizedBox(height: 16),
        PillInputField(
          systemImage: HeroAppIcons.solidCircleUser.data,
          placeholder: AppStrings.t(AppStringKeys.loginFirstName),
          controller: _firstName,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        PillInputField(
          systemImage: HeroAppIcons.circleUser.data,
          placeholder: AppStrings.t(AppStringKeys.loginLastNameOptional),
          controller: _lastName,
        ),
        const SizedBox(height: 16),
        _iCloudBackupChoice(auth),
        if (_iCloudSupported) const SizedBox(height: 16),
        _primaryButton(
          auth,
          AppStrings.t(AppStringKeys.loginCompleteRegistration),
          _firstName.text.isNotEmpty,
          () => auth.register(_firstName.text, _lastName.text),
        ),
      ],
    );
  }

  Widget _iCloudBackupChoice(AuthManager auth) {
    if (!_iCloudSupported) return const SizedBox.shrink();
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: c.card.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: c.divider.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              AppStrings.t(AppStringKeys.loginBackupToICloud),
              style: AppTextStyle.callout(c.textPrimary),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _showICloudBackupInfo,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.help_outline_rounded,
                size: 20,
                color: c.textSecondary,
              ),
            ),
          ),
          NavoGlassSwitch(
            value: _iCloudBackupRequested,
            onChanged: auth.isWorking
                ? null
                : (value) {
                    setState(() => _iCloudBackupRequested = value);
                    auth.configureICloudBackupForLogin(value);
                  },
          ),
        ],
      ),
    );
  }

  Future<void> _showICloudBackupInfo() async {
    await showGlassDialog<void>(
      context: context,
      title: AppStringKeys.loginICloudBackupInfoTitle,
      message: AppStrings.t(AppStringKeys.loginICloudBackupInfoMessage),
      actions: (dialogContext) => [
        glassDialogAction(
          label: AppStringKeys.confirmOk.l10n(dialogContext),
          emphasized: true,
          onTap: () => Navigator.of(dialogContext).pop(),
        ),
      ],
    );
  }

  Widget _loginFinalizingStep(String? errorMessage) {
    final c = context.colors;
    return Column(
      children: [
        if (errorMessage == null)
          const CircularProgressIndicator.adaptive(strokeWidth: 2.4)
        else
          Icon(Icons.cloud_off_rounded, size: 38, color: context.colors.danger),
        const SizedBox(height: 18),
        Text(
          errorMessage == null
              ? AppStrings.t(AppStringKeys.loginICloudBackupProgress)
              : AppStrings.t(AppStringKeys.loginICloudBackupFailed),
          textAlign: TextAlign.center,
          style: AppTextStyle.bodyLarge(
            c.textPrimary,
            weight: AppTextWeight.semibold,
          ),
        ),
        if (errorMessage != null) ...[
          const SizedBox(height: 8),
          Text(
            errorMessage,
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ],
      ],
    );
  }

  Widget _storeRequiredStep(
    AuthManager auth,
    AuthWaitPremiumPurchase purchase,
  ) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Telegram Premium',
          style: AppTextStyle.title(c.textPrimary),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          AppStrings.t(AppStringKeys.loginStoreRequired),
          textAlign: TextAlign.center,
          style: AppTextStyle.body(c.textPrimary),
        ),
        if (purchase.days > 0) ...[
          const SizedBox(height: 8),
          Text(
            AppStrings.t(AppStringKeys.loginStoreDuration, {
              'value1': purchase.days,
            }),
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ],
        if (purchase.supportEmail.isNotEmpty) ...[
          const SizedBox(height: 8),
          SelectableText(
            purchase.supportEmail,
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ],
        const SizedBox(height: 20),
        _primaryButton(
          auth,
          AppStrings.t(AppStringKeys.loginWithQrCode),
          true,
          () => _requestQrLogin(auth),
        ),
        TextButton(
          onPressed: auth.isWorking ? null : _showPhoneEntry,
          child: Text(AppStrings.t(AppStringKeys.loginReenterPhoneNumber)),
        ),
      ],
    );
  }

  Widget _credentialsNotice(AuthManager auth) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          AppIcon(
            HeroAppIcons.triangleExclamation,
            size: 40,
            color: context.colors.danger,
          ),
          const SizedBox(height: 12),
          Text(
            AppStrings.t(AppStringKeys.loginTelegramApiCredentialsMissing),
            style: AppTextStyle.title(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            AppStrings.t(AppStringKeys.loginTelegramApiSecretsInstructions) +
                AppStrings.t(AppStringKeys.loginTelegramApiPortalInstructions),
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textSecondary),
          ),
          const SizedBox(height: 18),
          _primaryButton(
            auth,
            AppStrings.t(AppStringKeys.loginConfigureCustomApi),
            true,
            () => _openApiSetup(auth),
          ),
        ],
      ),
    );
  }

  Future<void> _openApiSetup(AuthManager auth) async {
    await const LoginApiCredentialsRouteData().push<bool>(context);
  }

  // MARK: Building blocks

  Widget _primaryButton(
    AuthManager auth,
    String title,
    bool enabled,
    VoidCallback action,
  ) {
    final on = enabled && !auth.isWorking;
    return NavoGlassButton(
      prominent: true,
      height: AppMetric.primaryButtonHeight,
      borderRadius: AppRadius.pill,
      onPressed: on ? action : null,
      child: auth.isWorking
          ? const SizedBox(
              width: AppMetric.splashSpinnerSize,
              height: AppMetric.splashSpinnerSize,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            )
          : Text(
              title,
              style: const TextStyle(
                fontSize: AppTextSize.title,
                fontWeight: AppTextWeight.semibold,
              ),
            ),
    );
  }
}

class _VerificationCodeInput extends StatefulWidget {
  const _VerificationCodeInput({
    required this.controller,
    required this.length,
    required this.numericOnly,
    required this.enabled,
    required this.onChanged,
  });

  final TextEditingController controller;
  final int length;
  final bool numericOnly;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  State<_VerificationCodeInput> createState() => _VerificationCodeInputState();
}

class _VerificationCodeInputState extends State<_VerificationCodeInput> {
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
    _focusNode.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant _VerificationCodeInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_refresh);
    widget.controller.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    _focusNode.removeListener(_refresh);
    _focusNode.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final boxCount = math.max(4, math.min(widget.length, 8));
    final code = widget.controller.text;
    return Semantics(
      label: AppStrings.t(AppStringKeys.loginVerificationCode),
      textField: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? _focusNode.requestFocus : null,
        child: SizedBox(
          height: 58,
          child: Stack(
            children: [
              Positioned.fill(
                child: TextField(
                  focusNode: _focusNode,
                  controller: widget.controller,
                  enabled: widget.enabled,
                  keyboardType: widget.numericOnly
                      ? TextInputType.number
                      : TextInputType.text,
                  inputFormatters: [
                    if (widget.numericOnly)
                      FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(widget.length),
                  ],
                  autofillHints: const [AutofillHints.oneTimeCode],
                  autocorrect: false,
                  enableSuggestions: false,
                  enableInteractiveSelection: false,
                  showCursor: false,
                  style: AppTextStyle.body(
                    Colors.transparent,
                  ).copyWith(fontSize: 1, height: 1),
                  cursorColor: Colors.transparent,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    isCollapsed: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                  onChanged: widget.onChanged,
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 8.0;
                      final boxWidth = math.min(
                        48.0,
                        (constraints.maxWidth - gap * (boxCount - 1)) /
                            boxCount,
                      );
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < boxCount; i++) ...[
                            _VerificationCodeBox(
                              width: boxWidth,
                              value: i < code.length ? code[i] : '',
                              focused:
                                  _focusNode.hasFocus &&
                                  widget.enabled &&
                                  i == math.min(code.length, boxCount - 1),
                            ),
                            if (i != boxCount - 1) const SizedBox(width: gap),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
              if (widget.length > boxCount && code.length > boxCount)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: Text(
                      '${code.length}/${widget.length}',
                      style: AppTextStyle.caption(
                        c.textTertiary,
                        weight: AppTextWeight.semibold,
                      ).copyWith(decoration: TextDecoration.none),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VerificationCodeBox extends StatelessWidget {
  const _VerificationCodeBox({
    required this.width,
    required this.value,
    required this.focused,
  });

  final double width;
  final String value;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AnimatedContainer(
      duration: AppMotion.duration(context, const Duration(milliseconds: 160)),
      curve: Curves.easeOutCubic,
      width: width,
      height: 54,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: focused
            ? Color.alphaBlend(
                context.colors.action.withValues(alpha: 0.12),
                surfaceFill(context),
              )
            : surfaceFill(context),
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(
          color: focused ? context.colors.action : surfaceBorder(context),
          width: focused ? 1.8 : AppMetric.divider,
        ),
        boxShadow: focused
            ? [
                BoxShadow(
                  color: context.colors.action.withValues(alpha: 0.16),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Text(
        value,
        textAlign: TextAlign.center,
        style: AppTextStyle.display(c.textPrimary, weight: AppTextWeight.bold)
            .copyWith(
              fontSize: AppTextSize.largeDisplay,
              height: 1,
              decoration: TextDecoration.none,
            ),
      ),
    );
  }
}
