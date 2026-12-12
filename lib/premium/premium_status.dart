//
//  premium_status.dart
//
//  Single source of truth for the active account's Telegram Premium flag.
//  Seeds from getOption(is_premium) / getMe, then tracks updateOption.
//

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

class PremiumStatus extends ChangeNotifier {
  PremiumStatus._();
  static final PremiumStatus shared = PremiumStatus._();

  final TdClient _client = TdClient.shared;
  // ignore: cancel_subscriptions, unused_field
  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _started = false;
  bool _isPremium = false;

  bool get isPremium => _isPremium;

  Future<void> ensureStarted() async {
    if (_started) return;
    _started = true;
    _sub = _client
        .subscribe(
          types: const {
            'updateOption',
            'updateUser',
            'updateAuthorizationState',
          },
        )
        .listen(_onUpdate);
    await refresh();
  }

  void reset() {
    if (!_isPremium) return;
    _isPremium = false;
    notifyListeners();
  }

  Future<void> refresh({bool userInitiated = false}) async {
    final slot = _client.activeSlot;
    var next = _isPremium;
    try {
      final opt = await _client.query({
        '@type': 'getOption',
        'name': 'is_premium',
      }, refresh: userInitiated);
      final value = opt.boolean('value');
      if (value != null) {
        if (_client.activeSlot == slot) _setPremium(value);
        return;
      }
    } catch (_) {}
    try {
      if (_client.activeSlot != slot) return;
      final me = await _client.query({
        '@type': 'getMe',
      }, refresh: userInitiated);
      next = me.boolean('is_premium') ?? next;
    } catch (_) {}
    if (_client.activeSlot == slot) _setPremium(next);
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type == 'updateOption') {
      if (update.str('name') != 'is_premium') return;
      final value = update.obj('value');
      final next = value?.boolean('value') ?? value?.boolean('data');
      if (next != null) _setPremium(next);
      return;
    }
    if (update.type == 'updateUser') {
      final user = update.obj('user');
      final me = _client.cachedRead({'@type': 'getMe'});
      if (user != null && user.int64('id') == me?.int64('id')) {
        _setPremium(user.boolean('is_premium') ?? false);
      }
      return;
    }
    if (update.type == 'updateAuthorizationState') {
      final state = update.obj('authorization_state')?.type;
      if (state == 'authorizationStateReady') {
        unawaited(refresh());
      } else if (state == 'authorizationStateClosed' ||
          state == 'authorizationStateLoggingOut') {
        reset();
      }
    }
  }

  void _setPremium(bool next) {
    if (next == _isPremium) return;
    _isPremium = next;
    notifyListeners();
  }
}
