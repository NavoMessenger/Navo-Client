//
//  stars_balance.dart
//
//  Read-only Telegram Stars balance for gift send UI.
//

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

class StarsBalance extends ChangeNotifier {
  StarsBalance._();
  static final StarsBalance shared = StarsBalance._();

  // ignore: cancel_subscriptions, unused_field
  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _started = false;
  int _generation = 0;
  final _attempted = <int>{};
  final _pending = <int, Future<void>>{};
  int _starCount = 0;
  bool _known = false;
  int _knownSlot = -1;

  int get starCount => _starCount;
  bool get isKnown => _known;

  Future<void> ensureStarted() async {
    if (_started) return;
    _started = true;
    _sub = TdClient.shared
        .subscribe(
          types: const {
            'updateStarAmount',
            'updateOwnedStarCount',
            'updateAuthorizationState',
          },
        )
        .listen(_onUpdate);
    await refresh();
  }

  void reset() {
    _generation++;
    _attempted.clear();
    _pending.clear();
    _starCount = 0;
    _known = false;
    _knownSlot = -1;
    notifyListeners();
  }

  Future<void> refresh({bool userInitiated = false}) {
    if (!userInitiated && _known && _knownSlot == TdClient.shared.activeSlot)
      return Future.value();
    final client = TdClient.shared.requestClientId;
    final pending = _pending[client];
    if (pending != null) return pending;
    if (!userInitiated && !_attempted.add(client)) return Future.value();
    _attempted.add(client);
    late final Future<void> future;
    future = _load(userInitiated: userInitiated).whenComplete(() {
      if (identical(_pending[client], future)) _pending.remove(client);
    });
    _pending[client] = future;
    return future;
  }

  Future<void> _load({required bool userInitiated}) async {
    final generation = _generation;
    final td = TdClient.shared;
    final slot = td.activeSlot;
    final cached = td.latestUpdate('updateOwnedStarCount');
    if (!userInitiated && cached != null) {
      _onUpdate(cached);
      return;
    }
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final userId = me.int64('id') ?? 0;
      final result = await TdClient.shared.query({
        '@type': 'getStarTransactions',
        'owner_id': {'@type': 'messageSenderUser', 'user_id': userId},
        'offset': '',
        'limit': 1,
      });
      if (td.activeSlot != slot || generation != _generation) return;
      final latest = td.latestUpdate('updateOwnedStarCount');
      if (latest != null && (!userInitiated || !identical(latest, cached))) {
        _onUpdate(latest);
        return;
      }
      final amount = result.obj('star_amount');
      final count =
          amount?.int64('star_count') ??
          amount?.integer('star_count') ??
          result.int64('star_count') ??
          result.integer('star_count');
      if (count != null) {
        _set(count);
        return;
      }
    } catch (_) {}
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type == 'updateStarAmount' ||
        update.type == 'updateOwnedStarCount') {
      final amount = update.obj('star_amount') ?? update;
      final count =
          amount.int64('star_count') ??
          amount.integer('star_count') ??
          update.int64('star_count') ??
          update.integer('star_count');
      if (count != null) _set(count);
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

  void _set(int next) {
    if (_known && next == _starCount) return;
    _starCount = next;
    _known = true;
    _knownSlot = TdClient.shared.activeSlot;
    notifyListeners();
  }
}
