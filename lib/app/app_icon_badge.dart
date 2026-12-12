//
//  app_icon_badge.dart
//
//  Keeps the iOS launcher icon badge in sync with the active account's
//  unmuted unread total. Android receives the same call only to retire the
//  legacy synthetic badge notification; real message notifications own the
//  launcher dot/count there.
//

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../theme/theme_controller.dart';
import 'unread_badge_model.dart';

class AppIconBadge {
  AppIconBadge._();
  static final AppIconBadge shared = AppIconBadge._();

  static const _channel = MethodChannel('navo/app_badge');

  UnreadBadgeModel? _unread;
  ThemeController? _theme;
  VoidCallback? _unreadListener;
  VoidCallback? _themeListener;
  bool _started = false;
  int? _lastPushed;

  bool get _supported {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  Future<void> start({
    required UnreadBadgeModel unread,
    required ThemeController theme,
  }) async {
    if (!_supported || _started) return;
    _started = true;
    _unread = unread;
    _theme = theme;

    _unreadListener = () => unawaited(_push());
    unread.addListener(_unreadListener!);
    _themeListener = () => unawaited(_push());
    theme.addListener(_themeListener!);

    await _push();
  }

  Future<void> _push() async {
    final unread = _unread;
    final theme = _theme;
    if (unread == null || theme == null) return;

    final count = unread.countFor(theme.unreadBadgeMode);
    if (_lastPushed == count) return;
    _lastPushed = count;

    try {
      await _channel.invokeMethod('setBadge', {'count': count});
    } catch (e) {
      debugPrint('[Navo] app icon badge update failed: $e');
    }
  }
}
