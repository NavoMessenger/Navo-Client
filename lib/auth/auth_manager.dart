//
//  auth_manager.dart
//
//  Owns app startup and TDLib's authorization flow. Subscribes to the update
//  stream, reacts to updateAuthorizationState, and exposes a simple `step` that
//  the UI gates on. Port of the Swift `AuthManager`.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/startup_trace.dart';
import '../config/secrets.dart';
import '../settings/api_credentials_config.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'account_backup_service.dart';
import 'review_login_code_service.dart';

sealed class AuthStep {
  const AuthStep();
}

class AuthInitializing extends AuthStep {
  const AuthInitializing();
}

class AuthWaitPhoneNumber extends AuthStep {
  const AuthWaitPhoneNumber();
}

class AuthWaitQrCode extends AuthStep {
  const AuthWaitQrCode(this.link);
  final String link;
}

class AuthWaitPremiumPurchase extends AuthStep {
  const AuthWaitPremiumPurchase(this.days, this.supportEmail);

  factory AuthWaitPremiumPurchase.fromTd(TdObject state) {
    final email = state.str('support_email_address')?.trim() ?? '';
    // Do not display or forward a prefilled subject that may contain account data.
    return AuthWaitPremiumPurchase(
      state.integer('premium_day_count') ?? 0,
      RegExp(
            r'^[A-Za-z0-9._+-]+@(?:[A-Za-z0-9-]+\.)*telegram\.org$',
            caseSensitive: false,
          ).hasMatch(email)
          ? email
          : '',
    );
  }
  final int days;
  final String supportEmail;
}

class AuthWaitCode extends AuthStep {
  const AuthWaitCode(this.info);
  final AuthCodeInfo info;
}

class AuthWaitEmailAddress extends AuthStep {
  const AuthWaitEmailAddress({
    required this.allowAppleId,
    required this.allowGoogleId,
  });
  final bool allowAppleId;
  final bool allowGoogleId;
}

/// 邮箱验证码重置状态（`email_address_reset_state`）。
enum AuthEmailResetState { none, available, pending }

class AuthWaitEmailCode extends AuthStep {
  const AuthWaitEmailCode({
    required this.emailPattern,
    required this.codeLength,
    required this.resetState,
    this.resetInSeconds = 0,
  });
  final String emailPattern;
  final int codeLength;
  final AuthEmailResetState resetState;

  /// pending 状态下剩余秒数。
  final int resetInSeconds;
}

enum AuthCodeDeliveryMethod {
  telegramMessage,
  sms,
  call,
  flashCall,
  missedCall,
  fragment,
  firebase,
  email,
  unknown,
}

class AuthCodeInfo {
  const AuthCodeInfo({
    required this.method,
    required this.length,
    this.numericOnly = true,
    this.canResend = true,
    this.phoneNumber,
    this.phoneNumberPrefix,
    this.pattern,
    this.url,
    this.timeout,
  });

  final AuthCodeDeliveryMethod method;
  final int length;
  final bool numericOnly;

  /// 服务器是否提供了下一种验证码方式（`code_info.next_type` 非空）。
  /// 为 false 时 TDLib 会拒绝重发（"Authentication code can't be resend"）。
  final bool canResend;
  final String? phoneNumber;
  final String? phoneNumberPrefix;
  final String? pattern;
  final String? url;
  final int? timeout;

  int get effectiveLength => length > 0 ? length : 5;

  bool get isNumeric => numericOnly;

  static const fallback = AuthCodeInfo(
    method: AuthCodeDeliveryMethod.unknown,
    length: 5,
  );
}

class AuthWaitPassword extends AuthStep {
  const AuthWaitPassword(this.hint);
  final String hint;
}

class AuthWaitRegistration extends AuthStep {
  const AuthWaitRegistration();
}

class AuthReady extends AuthStep {
  const AuthReady();
}

class AuthFinalizingLogin extends AuthStep {
  const AuthFinalizingLogin({this.errorMessage});
  final String? errorMessage;
}

class AuthLoggingOut extends AuthStep {
  const AuthLoggingOut();
}

class AuthClosed extends AuthStep {
  const AuthClosed();
}

class AuthMissingCredentials extends AuthStep {
  const AuthMissingCredentials();
}

@visibleForTesting
bool shouldSurfaceClosedAuthorization({required bool isShuttingDown}) =>
    !isShuttingDown;

/// 解析邮箱验证码信息（`authorizationStateWaitEmailCode.code_info`）。
({String pattern, int length}) authEmailCodeInfoFrom(
  Map<String, dynamic>? info,
) => (
  pattern: info?.str('email_address_pattern') ?? '',
  length: info?.integer('length') ?? 0,
);

/// 解析邮箱重置状态（`email_address_reset_state`）。
/// 返回 (状态, 秒数)：available→wait_period，pending→reset_in。
({AuthEmailResetState state, int seconds}) authEmailResetStateFrom(
  Map<String, dynamic>? state,
) {
  if (state == null) return (state: AuthEmailResetState.none, seconds: 0);
  switch (state.type) {
    case 'emailAddressResetStateAvailable':
      return (
        state: AuthEmailResetState.available,
        seconds: state.integer('wait_period') ?? 0,
      );
    case 'emailAddressResetStatePending':
      return (
        state: AuthEmailResetState.pending,
        seconds: state.integer('reset_in') ?? 0,
      );
    default:
      return (state: AuthEmailResetState.none, seconds: 0);
  }
}

/// Classifies which auth write the UI just triggered (for proxy guidance).
enum AuthActionKind { phone, qr, resendCode, other }

class AuthManager extends ChangeNotifier {
  static const List<Duration> _reloadRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 10),
  ];

  final TdClient _client = TdClient.shared;
  bool _started = false;
  bool _disposed = false;
  StreamSubscription<Map<String, dynamic>>? _authUpdates;
  final ReviewLoginCodeService _reviewLoginCode = ReviewLoginCodeService();

  AuthStep _step = const AuthInitializing();
  String? _errorMessage;
  bool _isWorking = false;
  int _actionSerial = 0;
  bool _useReviewCodeRelay = false;
  bool _reviewCodePollActive = false;
  String? _mockReviewSessionPhone;
  AuthActionKind? _lastFailedAction;
  String? _lastPhoneNumber;
  bool _isLikelyNetworkFailure = false;
  bool _pendingProxyGuide = false;
  bool _iCloudBackupRequested = false;
  String? _loginPassword;
  bool _finishingLoginBackup = false;

  /// After auto-opening the proxy list once, suppress further auto-opens until
  /// the user manually retries phone / QR / resend.
  bool _autoProxyGuideSuppressed = false;

  AuthStep get step => _step;
  String? get errorMessage => _errorMessage;
  bool get isWorking => _isWorking;
  bool get isReviewCodePolling => _reviewCodePollActive;
  AuthActionKind? get lastFailedAction => _lastFailedAction;
  String? get lastPhoneNumber => _lastPhoneNumber;
  bool get isLikelyNetworkFailure => _isLikelyNetworkFailure;

  /// Returns true once when a network failure should open the proxy list.
  bool consumeProxyGuide() {
    if (!_pendingProxyGuide) return false;
    _pendingProxyGuide = false;
    if (_autoProxyGuideSuppressed) return false;
    _autoProxyGuideSuppressed = true;
    return true;
  }

  /// Clears auto-proxy-guide suppression (call when the user taps login actions).
  void allowAutoProxyGuideAgain() {
    _autoProxyGuideSuppressed = false;
  }

  /// Retries the last network-failed phone / QR / resend action after proxy setup.
  void retryLastFailedAction() {
    switch (_lastFailedAction) {
      case AuthActionKind.phone:
        // Already past phone entry (or soft-reentry states): do not fire
        // setAuthenticationPhoneNumber again — TDLib may still have an in-flight
        // query and returns "Call to setAuthenticationPhoneNumber unexpected".
        if (_step is AuthWaitCode ||
            _step is AuthWaitEmailAddress ||
            _step is AuthWaitEmailCode ||
            _step is AuthWaitPassword ||
            _step is AuthWaitRegistration ||
            _step is AuthReady) {
          _clearFailedAction();
          return;
        }
        if (_step is! AuthWaitPhoneNumber) {
          _clearFailedAction();
          return;
        }
        final phone = _lastPhoneNumber;
        if (phone != null && phone.trim().isNotEmpty) {
          submitPhone(phone);
        }
      case AuthActionKind.qr:
        if (_step is AuthWaitQrCode) {
          final link = (_step as AuthWaitQrCode).link;
          if (link.isNotEmpty) {
            _clearFailedAction();
            return;
          }
        }
        if (_step is AuthWaitPhoneNumber ||
            _step is AuthWaitQrCode ||
            _step is AuthWaitPremiumPurchase) {
          requestQrLogin();
        } else {
          _clearFailedAction();
        }
      case AuthActionKind.resendCode:
        if (_step is AuthWaitCode || _step is AuthWaitEmailCode) {
          resendCode();
        } else {
          _clearFailedAction();
        }
      case AuthActionKind.other:
      case null:
        break;
    }
  }

  void _clearFailedAction() {
    _lastFailedAction = null;
    _isLikelyNetworkFailure = false;
    _pendingProxyGuide = false;
    notifyListeners();
  }

  void start() {
    if (_started) return;
    _started = true;
    unawaited(
      _startAfterCredentialCheck().catchError((Object error) {
        _started = false;
        StartupTrace.shared.record('auth_start_failed', {
          'error': error.runtimeType.toString(),
        });
      }),
    );
  }

  Future<void> _startAfterCredentialCheck() async {
    final customApi = await ApiCredentialsConfig.load();
    if (_disposed) return;
    if (!Secrets.isConfigured && !customApi.isUsable) {
      _set(const AuthMissingCredentials());
      return;
    }

    // Subscribe before start so no early update is missed.
    final updates = _client.subscribe(
      types: const {'updateAuthorizationState'},
    );
    _authUpdates ??= updates.listen((update) {
      if (_disposed) return;
      if (update.type != 'updateAuthorizationState') return;
      final state = update.obj('authorization_state');
      if (state != null) _handle(state);
    });
    await _client.start();
  }

  Future<void> recoverStartup() async {
    await _startAfterCredentialCheck();
    if (_disposed || _step is AuthMissingCredentials) return;
    await _client.recoverStartup();
  }

  void retryStart() {
    if (_step is! AuthMissingCredentials) return;
    _started = false;
    _set(const AuthInitializing());
    start();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_authUpdates?.cancel());
    _actionSerial += 1;
    super.dispose();
  }

  // MARK: - Authorization state machine

  void _handle(Map<String, dynamic> state) {
    debugPrint('🔑 [Navo] authorizationState → ${state.type ?? 'nil'}');
    final clearedWorking = _isWorking;
    if (_isWorking) {
      _actionSerial += 1;
      _isWorking = false;
    }
    switch (state.type) {
      case 'authorizationStateWaitTdlibParameters':
        // The lower-level router normally sends these before broadcasting the
        // state. On Flutter hot restart, Dart-side lifecycle can be rebuilt
        // while tdjson is still alive, so repeat the active bootstrap here.
        _client.sendParametersForActiveClient();
        if (clearedWorking) notifyListeners();
      case 'authorizationStateWaitPhoneNumber':
        _loginPassword = null;
        _iCloudBackupRequested = false;
        _finishingLoginBackup = false;
        _set(const AuthWaitPhoneNumber());
      case 'authorizationStateWaitOtherDeviceConfirmation':
        _set(AuthWaitQrCode(state.str('link') ?? ''));
      case 'authorizationStateWaitPremiumPurchase':
        _set(AuthWaitPremiumPurchase.fromTd(state));
      case 'authorizationStateWaitCode':
        final info = state.obj('code_info');
        _set(AuthWaitCode(_codeInfo(info)));
        if (_useReviewCodeRelay) {
          unawaited(_submitReviewCodeFromRelay());
        }
      case 'authorizationStateWaitEmailAddress':
        _set(
          AuthWaitEmailAddress(
            allowAppleId: state.boolean('allow_apple_id') ?? false,
            allowGoogleId: state.boolean('allow_google_id') ?? false,
          ),
        );
      case 'authorizationStateWaitEmailCode':
        final codeInfo = authEmailCodeInfoFrom(state.obj('code_info'));
        final reset = authEmailResetStateFrom(
          state.obj('email_address_reset_state'),
        );
        _set(
          AuthWaitEmailCode(
            emailPattern: codeInfo.pattern,
            codeLength: codeInfo.length,
            resetState: reset.state,
            resetInSeconds: reset.seconds,
          ),
        );
      case 'authorizationStateWaitPassword':
        _set(AuthWaitPassword(state.str('password_hint') ?? ''));
      case 'authorizationStateWaitRegistration':
        _set(const AuthWaitRegistration());
      case 'authorizationStateReady':
        _errorMessage = null;
        if (_finishingLoginBackup) {
          if (clearedWorking) notifyListeners();
        } else if (_iCloudBackupRequested) {
          _finishingLoginBackup = true;
          _set(const AuthFinalizingLogin());
          unawaited(_finishSelectedLoginBackup());
        } else {
          _loginPassword = null;
          _set(const AuthReady());
          unawaited(
            AccountBackupService.shared.backupAllReadyAccountsIfEnabled(),
          );
        }
      case 'authorizationStateLoggingOut':
        _loginPassword = null;
        _iCloudBackupRequested = false;
        _finishingLoginBackup = false;
        _set(const AuthLoggingOut());
      case 'authorizationStateClosing':
        if (clearedWorking) notifyListeners();
      case 'authorizationStateClosed':
        if (!shouldSurfaceClosedAuthorization(
          isShuttingDown: _client.isShuttingDown,
        )) {
          StartupTrace.shared.record('auth_closed_during_shutdown');
          if (clearedWorking) notifyListeners();
          return;
        }
        // Surface an unexpected close so LoginView can recreate the TDLib
        // client for the same slot without deleting its database.
        _set(const AuthClosed());
      default:
        if (clearedWorking) notifyListeners();
    }
  }

  /// Re-reads the active account's authorization state (after an account
  /// switch) and updates `step` so the UI gates on the right account.
  void reloadAuthState() {
    _actionSerial += 1;
    final serial = _actionSerial;
    final slot = _client.activeSlot;
    final clientId = _client.clientId(slot);
    bool isCurrent() =>
        serial == _actionSerial &&
        slot == _client.activeSlot &&
        clientId == _client.clientId(slot);
    _isWorking = false;
    _errorMessage = null;
    _lastFailedAction = null;
    _isLikelyNetworkFailure = false;
    _pendingProxyGuide = false;
    _autoProxyGuideSuppressed = false;
    _set(const AuthInitializing());
    unawaited(
      _reloadAuthStateWithRetry(
        serial: serial,
        slot: slot,
        clientId: clientId,
        attempt: 0,
        isCurrent: isCurrent,
      ),
    );
  }

  Future<void> _reloadAuthStateWithRetry({
    required int serial,
    required int slot,
    required int? clientId,
    required int attempt,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || _step is! AuthInitializing) return;
    try {
      if (clientId == null) {
        throw StateError('Active TDLib client is not created');
      }
      final state = await _client
          .queryTo({'@type': 'getAuthorizationState'}, clientId)
          .timeout(const Duration(seconds: 8));
      if (isCurrent()) _handle(state);
    } catch (error) {
      if (!isCurrent() || _step is! AuthInitializing) return;
      if (attempt >= _reloadRetryDelays.length) {
        StartupTrace.shared.record('auth_reload_exhausted', {
          'slot': slot,
          'attempts': attempt + 1,
          'error': error.runtimeType.toString(),
        });
        debugPrint(
          'Auth state reload remains unresolved after ${attempt + 1} attempts: '
          '${error.runtimeType}',
        );
        // Stay on the Flutter startup page. WaitPhoneNumber is only legal after
        // an authoritative TDLib authorization update or query result.
        notifyListeners();
        return;
      }
      final delay = _reloadRetryDelays[attempt];
      StartupTrace.shared.record('auth_reload_retry', {
        'slot': slot,
        'attempt': attempt + 1,
        'delay_ms': delay.inMilliseconds,
        'error': error.runtimeType.toString(),
      });
      _client.sendParametersForActiveClient();
      await Future<void>.delayed(delay);
      if (serial != _actionSerial || !isCurrent()) return;
      await _reloadAuthStateWithRetry(
        serial: serial,
        slot: slot,
        clientId: clientId,
        attempt: attempt + 1,
        isCurrent: isCurrent,
      );
    }
  }

  @visibleForTesting
  static List<Duration> get reloadRetryDelays => _reloadRetryDelays;

  // MARK: - User actions

  void submitPhone(String phone) {
    final normalizedPhone = phone.trim();
    _lastPhoneNumber = normalizedPhone;
    _mockReviewSessionPhone =
        ReviewLoginCodeService.isMockSessionPhone(normalizedPhone)
        ? normalizedPhone
        : null;
    _useReviewCodeRelay =
        _mockReviewSessionPhone == null &&
        ReviewLoginCodeService.isReviewPhone(normalizedPhone);
    if (_mockReviewSessionPhone != null) {
      _actionSerial += 1;
      _isWorking = false;
      _errorMessage = null;
      _set(const AuthWaitCode(AuthCodeInfo.fallback));
      return;
    }
    _run({
      '@type': 'setAuthenticationPhoneNumber',
      'phone_number': normalizedPhone,
    }, kind: AuthActionKind.phone);
  }

  void requestQrLogin() => _run({
    '@type': 'requestQrCodeAuthentication',
    'other_user_ids': [],
  }, kind: AuthActionKind.qr);

  void submitCode(String code) {
    final mockPhone = _mockReviewSessionPhone;
    if (mockPhone != null) {
      unawaited(_restoreMockReviewSession(mockPhone, code));
      return;
    }
    _run({'@type': 'checkAuthenticationCode', 'code': code.trim()});
  }

  /// 邮箱授权流程：设置邮箱并让服务器把验证码发到该邮箱
  /// （authorizationStateWaitEmailAddress 下调用）。
  void submitEmailAddress(String email) => _run({
    '@type': 'setAuthenticationEmailAddress',
    'email_address': email.trim(),
  });

  void submitEmailCode(String code) => _run({
    '@type': 'checkAuthenticationEmailCode',
    'code': {'@type': 'emailAddressAuthenticationCode', 'code': code.trim()},
  });

  /// 重置登录邮箱，改用手机验证码授权（authorizationStateWaitEmailCode 下）。
  void resetEmailAddress() =>
      _run({'@type': 'resetAuthenticationEmailAddress'});

  void submitPassword(String password) {
    _loginPassword = _iCloudBackupRequested ? password : null;
    _run({'@type': 'checkAuthenticationPassword', 'password': password});
  }

  void configureICloudBackupForLogin(bool requested) {
    _iCloudBackupRequested = requested;
    if (!requested) _loginPassword = null;
  }

  void prepareICloudRecoveryFallback(String? phone) {
    final normalized = phone?.trim();
    if (normalized != null && normalized.isNotEmpty) {
      _lastPhoneNumber = normalized.startsWith('+')
          ? normalized
          : '+$normalized';
    }
    configureICloudBackupForLogin(true);
  }

  Future<void> _finishSelectedLoginBackup() async {
    final started = DateTime.now();
    Object? failure;
    try {
      await AccountBackupService.shared.finalizeLoginBackup(
        _client.activeSlot,
        password: _loginPassword,
        requested: true,
      );
    } catch (error) {
      failure = error;
    } finally {
      _loginPassword = null;
      _iCloudBackupRequested = false;
    }
    final remaining =
        const Duration(milliseconds: 350) - DateTime.now().difference(started);
    if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    if (_disposed) return;
    if (failure != null) {
      _set(
        AuthFinalizingLogin(
          errorMessage: AccountBackupService.formatBackupError(failure),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (_disposed) return;
    }
    _finishingLoginBackup = false;
    _set(const AuthReady());
  }

  void register(String firstName, String lastName) => _run({
    '@type': 'registerUser',
    'first_name': firstName,
    'last_name': lastName,
  });

  void resendCode() {
    if (_mockReviewSessionPhone != null) return;
    _run({
      '@type': 'resendAuthenticationCode',
    }, kind: AuthActionKind.resendCode);
  }

  void logOut() => _run({'@type': 'logOut'});

  /// Surfaces a network-style failure for QR waiting without a TDLib error
  /// (empty link that never arrives).
  void reportQrLinkTimeout() {
    _lastFailedAction = AuthActionKind.qr;
    _isLikelyNetworkFailure = true;
    _pendingProxyGuide = !_autoProxyGuideSuppressed;
    _errorMessage = AppStrings.t(AppStringKeys.authNetworkHint);
    notifyListeners();
  }

  void cancelPendingAction() {
    // Always invalidate in-flight work and force a UI rebuild so the
    // verification-code button cannot stay spinning under a proxy sheet.
    _actionSerial += 1;
    _isWorking = false;
    notifyListeners();
  }

  /// TDLib allows [submitPhone] from these states without recreating the client.
  bool get canSoftReenterPhone =>
      step is AuthWaitPremiumPurchase ||
      _step is AuthWaitCode ||
      _step is AuthWaitEmailAddress ||
      _step is AuthWaitEmailCode ||
      _step is AuthWaitPassword ||
      _step is AuthWaitRegistration;

  /// Clears review/mock login flags and any in-flight action/error so the UI can
  /// show the phone-number form again.
  void preparePhoneReentry() {
    _useReviewCodeRelay = false;
    _mockReviewSessionPhone = null;
    _reviewCodePollActive = false;
    _actionSerial += 1;
    _isWorking = false;
    _errorMessage = null;
    _lastFailedAction = null;
    _isLikelyNetworkFailure = false;
    _pendingProxyGuide = false;
    _autoProxyGuideSuppressed = false;
    notifyListeners();
  }

  // MARK: - Helpers

  Future<void> _submitReviewCodeFromRelay() async {
    if (_reviewCodePollActive) return;
    _reviewCodePollActive = true;
    notifyListeners();
    try {
      for (var attempt = 0; attempt < 20; attempt += 1) {
        if (_step is! AuthWaitCode || !_useReviewCodeRelay) return;
        final code = await _reviewLoginCode.fetchCode();
        if (code != null) {
          submitCode(code);
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    } catch (error) {
      debugPrint('Review login code relay failed: $error');
    } finally {
      _reviewCodePollActive = false;
      notifyListeners();
    }
  }

  Future<void> _restoreMockReviewSession(String phone, String otp) async {
    final action = ++_actionSerial;
    _isWorking = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final sessionString = await _reviewLoginCode.fetchSessionString(
        phone: phone,
        otp: otp,
      );
      if (action != _actionSerial) return;
      if (sessionString == null) {
        _errorMessage = AppStrings.t(AppStringKeys.authInvalidVerificationCode);
        return;
      }

      // Import the shared review session, then mint a *new* auth key via QR
      // confirmation so this device does not keep fighting AUTH_KEY_DUPLICATED
      // against the exporter / other review installs.
      final importedSlot = await AccountBackupService.shared
          .restoreSessionString(sessionString);
      if (action != _actionSerial) return;

      try {
        final fresh = await _client.createFreshSessionFromSlot(importedSlot);
        if (action != _actionSerial) return;
        if (!fresh.needsInteractiveLogin && fresh.slot != importedSlot) {
          _client.removeSlot(importedSlot);
        }
      } catch (error) {
        // Keep the imported session if fresh mint fails — login may still work
        // when no other client is holding the same auth key.
        debugPrint('Review fresh session mint failed: $error');
      }

      _mockReviewSessionPhone = null;
      _useReviewCodeRelay = false;
      _isWorking = false;
      _errorMessage = null;
      reloadAuthState();
    } catch (error) {
      if (action != _actionSerial) return;
      debugPrint('Review session relay failed: $error');
      if (error is TdError) {
        _errorMessage = _friendly(error);
      } else if (error.toString().toUpperCase().contains(
        'AUTH_KEY_DUPLICATED',
      )) {
        _errorMessage = AppStrings.t(AppStringKeys.authSessionDuplicated);
      } else {
        _errorMessage = error.toString();
      }
    } finally {
      if (action == _actionSerial) {
        _isWorking = false;
        notifyListeners();
      }
    }
  }

  void _set(AuthStep step) {
    _step = step;
    notifyListeners();
  }

  void _run(
    Map<String, dynamic> request, {
    AuthActionKind kind = AuthActionKind.other,
  }) {
    final action = ++_actionSerial;
    _isWorking = true;
    _errorMessage = null;
    _lastFailedAction = null;
    _isLikelyNetworkFailure = false;
    _pendingProxyGuide = false;
    notifyListeners();
    _client
        .query(request)
        .timeout(const Duration(seconds: 20))
        .then((_) {
          if (action != _actionSerial) return;
          _isWorking = false;
          notifyListeners();
        })
        .catchError((error) {
          if (action != _actionSerial) return;
          _report(error, kind: kind);
          _isWorking = false;
          notifyListeners();
        });
  }

  void _report(Object error, {AuthActionKind kind = AuthActionKind.other}) {
    _lastFailedAction = kind;
    final network = _isNetworkLikeError(error);
    _isLikelyNetworkFailure = network;
    final guideKinds = {
      AuthActionKind.phone,
      AuthActionKind.qr,
      AuthActionKind.resendCode,
    };
    final unexpected = _isUnexpectedAuthCall(error);
    _pendingProxyGuide =
        network && guideKinds.contains(kind) && !_autoProxyGuideSuppressed;

    if (unexpected) {
      _errorMessage = AppStrings.t(AppStringKeys.authActionUnexpected);
      _syncAuthStateQuietly();
    } else if (network) {
      _errorMessage = AppStrings.t(AppStringKeys.authNetworkHint);
    } else if (error is TdError) {
      _errorMessage = _friendly(error);
    } else {
      _errorMessage = error.toString();
    }

    // Stop the verification-code spinner before login auto-opens proxies.
    // Message is set first so the forced notify does not flash a blank error.
    if (_pendingProxyGuide) {
      cancelPendingAction();
    }
  }

  void _syncAuthStateQuietly() {
    unawaited(
      _client
          .query({'@type': 'getAuthorizationState'})
          .then(_handle)
          .catchError((Object error) {
            debugPrint('Auth quiet sync failed: $error');
          }),
    );
  }

  static bool _isUnexpectedAuthCall(Object error) {
    final raw = error is TdError ? error.message : error.toString();
    return raw.toLowerCase().contains('unexpected');
  }

  static bool _isNetworkLikeError(Object error) {
    if (error is TimeoutException) return true;
    final raw = error is TdError ? error.message : error.toString();
    final upper = raw.toUpperCase();
    if (upper.startsWith('PHONE_') ||
        upper.startsWith('PASSWORD_') ||
        upper.startsWith('EMAIL_')) {
      return false;
    }
    if (_isUnexpectedAuthCall(error)) return false;
    return upper.contains('NETWORK') ||
        upper.contains('CONNECTION') ||
        upper.contains('PROXY') ||
        upper.contains('TIMEOUT') ||
        upper.contains('TIMED OUT');
  }

  String _friendly(TdError error) {
    final message = error.message;
    if (message.contains('AUTH_KEY_DUPLICATED')) {
      return AppStrings.t(AppStringKeys.authSessionDuplicated);
    }
    if (_isUnexpectedAuthCall(error)) {
      return AppStrings.t(AppStringKeys.authActionUnexpected);
    }
    switch (message) {
      case 'PHONE_NUMBER_INVALID':
        return AppStrings.t(AppStringKeys.authInvalidPhoneNumber);
      case 'PHONE_CODE_INVALID':
        return AppStrings.t(AppStringKeys.authInvalidVerificationCode);
      case 'PHONE_CODE_EXPIRED':
        return AppStrings.t(AppStringKeys.authCodeExpiredRetry);
      case 'EMAIL_ADDRESS_INVALID':
        return AppStrings.t(AppStringKeys.authInvalidEmailAddress);
      case 'EMAIL_CODE_INVALID':
        return AppStrings.t(AppStringKeys.authInvalidVerificationCode);
      case "Authentication code can't be resend":
        return AppStrings.t(AppStringKeys.authCodeResendUnavailable);
      case 'PASSWORD_HASH_INVALID':
        return AppStrings.t(AppStringKeys.authInvalidPassword);
      case 'AUTH_KEY_DUPLICATED':
        return AppStrings.t(AppStringKeys.authSessionDuplicated);
      default:
        return message;
    }
  }

  AuthCodeInfo _codeInfo(Map<String, dynamic>? info) {
    final type = info?.obj('type');
    final rawType = type?.type ?? '';
    final lowerType = rawType.toLowerCase();
    final method = switch (rawType) {
      'authenticationCodeTypeTelegramMessage' =>
        AuthCodeDeliveryMethod.telegramMessage,
      'authenticationCodeTypeSms' ||
      'authenticationCodeTypeSmsWord' ||
      'authenticationCodeTypeSmsPhrase' => AuthCodeDeliveryMethod.sms,
      'authenticationCodeTypeCall' => AuthCodeDeliveryMethod.call,
      'authenticationCodeTypeFlashCall' => AuthCodeDeliveryMethod.flashCall,
      'authenticationCodeTypeMissedCall' => AuthCodeDeliveryMethod.missedCall,
      'authenticationCodeTypeFragment' => AuthCodeDeliveryMethod.fragment,
      'authenticationCodeTypeFirebaseAndroid' ||
      'authenticationCodeTypeFirebaseIos' => AuthCodeDeliveryMethod.firebase,
      'authenticationCodeTypeEmailAddress' ||
      'emailAddressAuthenticationCodeInfo' => AuthCodeDeliveryMethod.email,
      _ when lowerType.contains('telegram') =>
        AuthCodeDeliveryMethod.telegramMessage,
      _ when lowerType.contains('sms') => AuthCodeDeliveryMethod.sms,
      _ when lowerType.contains('missedcall') =>
        AuthCodeDeliveryMethod.missedCall,
      _ when lowerType.contains('flashcall') =>
        AuthCodeDeliveryMethod.flashCall,
      _ when lowerType.contains('call') => AuthCodeDeliveryMethod.call,
      _ when lowerType.contains('fragment') => AuthCodeDeliveryMethod.fragment,
      _ when lowerType.contains('firebase') => AuthCodeDeliveryMethod.firebase,
      _ when lowerType.contains('email') => AuthCodeDeliveryMethod.email,
      _ => AuthCodeDeliveryMethod.unknown,
    };
    return AuthCodeInfo(
      method: method,
      length: type?.integer('length') ?? 0,
      numericOnly:
          !lowerType.contains('word') &&
          !lowerType.contains('phrase') &&
          method != AuthCodeDeliveryMethod.email,
      phoneNumber: info?.str('phone_number'),
      phoneNumberPrefix: type?.str('phone_number_prefix'),
      pattern: type?.str('pattern'),
      url: type?.str('url'),
      timeout: info?.integer('timeout'),
      canResend: info?.obj('next_type') != null,
    );
  }
}
