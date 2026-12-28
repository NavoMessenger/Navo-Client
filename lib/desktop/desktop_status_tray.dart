//
//  desktop_status_tray.dart
//
//  Bridges AccountStore + unread badge to the native macOS/Windows tray
//  (menu-bar status item / system tray): account switcher, Open, Quit.
//

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app/app_shutdown.dart';
import '../app/unread_badge_model.dart';
import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../l10n/app_localizations.dart';
import '../l10n/telegram_language_controller.dart';
import '../theme/theme_controller.dart';

class DesktopStatusTray {
  DesktopStatusTray._();
  static final DesktopStatusTray shared = DesktopStatusTray._();

  void Function()? openAssistant;
  static const _channel = MethodChannel('navo/desktop_tray');

  AccountStore? _accounts;
  AuthManager? _auth;
  ThemeController? _theme;
  UnreadBadgeModel? _unread;
  VoidCallback? _accountsListener;
  VoidCallback? _themeListener;
  VoidCallback? _localeListener;
  VoidCallback? _unreadListener;
  bool _started = false;

  bool get _supported {
    if (kIsWeb) return false;
    return Platform.isMacOS || Platform.isWindows;
  }

  Future<void> start({
    required AccountStore accounts,
    required AuthManager auth,
    required ThemeController theme,
    required UnreadBadgeModel unread,
  }) async {
    if (!_supported || _started) return;
    _started = true;
    _accounts = accounts;
    _auth = auth;
    _theme = theme;
    _unread = unread;

    _channel.setMethodCallHandler(_onNativeCall);

    _accountsListener = () => unawaited(_push());
    accounts.addListener(_accountsListener!);
    _themeListener = () => unawaited(_push());
    theme.addListener(_themeListener!);
    _localeListener = () => unawaited(_push());
    TelegramLanguageController.shared.addListener(_localeListener!);
    _unreadListener = () => unawaited(_push());
    unread.addListener(_unreadListener!);

    await accounts.refresh();
    await _push();
  }

  Future<void> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'showApp':
        break;
      case 'openAI':
        openAssistant?.call();
      case 'quitApp':
        await AppShutdown.shared.prepare();
      case 'switchAccount':
        final args = call.arguments;
        final slot = args is Map ? args['slot'] as int? : null;
        final accounts = _accounts;
        final auth = _auth;
        if (slot != null && accounts != null && auth != null) {
          accounts.switchTo(slot, auth);
        }
      default:
        break;
    }
  }

  Future<void> _push() async {
    final accounts = _accounts;
    final theme = _theme;
    final unreadModel = _unread;
    if (accounts == null || theme == null || unreadModel == null) return;

    final mode = theme.unreadBadgeMode;
    final unread = unreadModel.countFor(mode);
    // Explicit int avoids codec quirks; native sides format 99+.
    final unreadCount = unread < 0 ? 0 : unread;

    final payload = <String, dynamic>{
      'unreadCount': unreadCount,
      'aiLabel': AppStrings.t(AppStringKeys.aiAssistantTitle),
      'openLabel': AppStrings.t(AppStringKeys.trayOpenNavo),
      'quitLabel': AppStrings.t(AppStringKeys.trayQuit),
      'accounts': [
        for (final s in accounts.summaries)
          {
            'slot': s.slot,
            'name': s.name,
            'avatarPath': s.avatarPath,
            'active': s.slot == accounts.activeSlot,
            'unreadCount': s.countFor(mode) < 0 ? 0 : s.countFor(mode),
          },
      ],
    };

    // Coalesce bursts (read-inbox + local delta often flip 3↔4 in one frame).
    _pendingPayload = payload;
    _pushTimer?.cancel();
    _pushTimer = Timer(const Duration(milliseconds: 80), () {
      unawaited(_flushPush());
    });
  }

  Map<String, dynamic>? _pendingPayload;
  Timer? _pushTimer;
  int? _lastPushedUnread;

  Future<void> _flushPush() async {
    final payload = _pendingPayload;
    _pendingPayload = null;
    if (payload == null) return;
    final unreadCount = payload['unreadCount'] as int? ?? 0;
    try {
      await _channel.invokeMethod('update', payload);
      if (kDebugMode && unreadCount != _lastPushedUnread) {
        final mode = _theme?.unreadBadgeMode;
        debugPrint('[Navo] desktop tray unread=$unreadCount mode=$mode');
      }
      _lastPushedUnread = unreadCount;
    } catch (e) {
      debugPrint('[Navo] desktop tray update failed: $e');
    }
  }
}
