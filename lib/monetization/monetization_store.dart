//
//  monetization_store.dart
//
//  Shared cache of Telegram Stars / TON revenue balances for the channel and
//  bot profile "earnings" rows. Subscribes to updateStarRevenueStatus /
//  updateChatRevenueAmount / updateTonRevenueStatus so the profile row and
//  the earnings screen refresh in real time (mirrors the official
//  BotStarsController).
//

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'monetization_models.dart';

class MonetizationStore extends ChangeNotifier {
  MonetizationStore._();
  static final MonetizationStore shared = MonetizationStore._();

  // ignore: cancel_subscriptions, unused_field
  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _started = false;
  int _generation = 0;
  final _attempted = <(int, String, int)>{};
  final _pending = <(int, String, int), Future<void>>{};
  Future<void> _ensureRead(
    String kind,
    int id,
    Future<void> Function() read, {
    bool refresh = false,
  }) {
    final key = (TdClient.shared.activeSlot, kind, id);
    final pending = _pending[key];
    if (pending != null) return pending;
    if (!refresh && !_attempted.add(key)) return Future.value();
    _attempted.add(key);
    late final Future<void> future;
    future = Future<void>.sync(read).whenComplete(() {
      if (identical(_pending[key], future)) _pending.remove(key);
    });
    _pending[key] = future;
    return future;
  }

  final Map<int, StarRevenueStatus> _starStatus = {};
  final Map<int, ChatRevenueAmount> _chatAmount = {};
  final Map<int, TonRevenueStatus> _botTonStatus = {};
  final Map<int, bool> _starHasTx = {};
  final Map<int, bool> _chatHasTx = {};
  TonRevenueStatus? _tonStatus;

  void ensureStarted() {
    if (_started) return;
    _started = true;
    _sub = TdClient.shared
        .subscribe(
          types: const {
            'updateStarRevenueStatus',
            'updateChatRevenueAmount',
            'updateTonRevenueStatus',
            'updateAuthorizationState',
          },
        )
        .listen(_onUpdate);
  }

  StarRevenueStatus? starStatusFor(int ownerId) => _starStatus[ownerId];

  ChatRevenueAmount? chatAmountFor(int chatId) => _chatAmount[chatId];

  TonRevenueStatus? get tonStatus => _tonStatus;

  TonRevenueStatus? tonStatusFor(int ownerId) => _botTonStatus[ownerId];

  bool hasStarTransactions(int ownerId) => _starHasTx[ownerId] ?? false;

  bool hasChatTransactions(int chatId) => _chatHasTx[chatId] ?? false;

  void reset() {
    _generation++;
    _attempted.clear();
    _pending.clear();
    _starStatus.clear();
    _chatAmount.clear();
    _botTonStatus.clear();
    _starHasTx.clear();
    _chatHasTx.clear();
    _tonStatus = null;
    notifyListeners();
  }

  /// Balance probe for one owner (bot user or channel chat). Called by the
  /// profile pages once the revenue permission is known.
  Future<void> refreshOwner(
    int ownerId, {
    required bool isChat,
    bool refresh = false,
  }) => _ensureRead(
    isChat ? 'chat' : 'user',
    ownerId,
    () => _loadOwner(ownerId, isChat: isChat),
    refresh: refresh,
  );

  Future<void> _loadOwner(int ownerId, {required bool isChat}) async {
    final slot = TdClient.shared.activeSlot, generation = _generation;
    final client = TdClient.shared.clientId(slot);
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) {
      if (TdClient.shared.activeSlot != slot ||
          _generation != generation ||
          client == null)
        return Future.error(StateError('Stale revenue read'));
      return TdClient.shared.queryTo(request, client);
    }

    bool current() =>
        TdClient.shared.activeSlot == slot && _generation == generation;
    ensureStarted();
    final owner = isChat
        ? {'@type': 'messageSenderChat', 'chat_id': ownerId}
        : {'@type': 'messageSenderUser', 'user_id': ownerId};
    try {
      final stats = await query({
        '@type': 'getStarRevenueStatistics',
        'owner_id': owner,
        'is_dark': false,
      });
      if (!current()) return;
      final status = StarRevenueStatus.fromJson(stats.obj('status'));
      if (status != null) _starStatus[ownerId] = status;
    } catch (_) {}
    try {
      final tx = await query({
        '@type': 'getStarTransactions',
        'owner_id': owner,
        'subscription_id': '',
        'direction': {'@type': 'transactionDirectionIncoming'},
        'offset': '',
        'limit': 1,
      });
      if (!current()) return;
      _starHasTx[ownerId] =
          (tx.objects('transactions') ?? const <Map<String, dynamic>>[])
              .isNotEmpty;
    } catch (_) {}
    if (isChat) {
      try {
        final chatStats = await query({
          '@type': 'getChatRevenueStatistics',
          'chat_id': ownerId,
          'is_dark': false,
        });
        if (!current()) return;
        final amount = ChatRevenueAmount.fromJson(
          chatStats.obj('revenue_amount'),
        );
        if (amount != null) _chatAmount[ownerId] = amount;
      } catch (_) {}
      try {
        final tx = await query({
          '@type': 'getChatRevenueTransactions',
          'chat_id': ownerId,
          'offset': '',
          'limit': 1,
        });
        if (!current()) return;
        _chatHasTx[ownerId] =
            (tx.objects('transactions') ?? const <Map<String, dynamic>>[])
                .isNotEmpty;
      } catch (_) {}
    }
    notifyListeners();
  }

  void _onUpdate(Map<String, dynamic> update) {
    switch (update.type) {
      case 'updateStarRevenueStatus':
        final ownerId = _senderId(update.obj('owner_id'));
        final status = StarRevenueStatus.fromJson(update.obj('status'));
        if (ownerId == null || status == null) return;
        _starStatus[ownerId] = status;
        notifyListeners();
      case 'updateChatRevenueAmount':
        final chatId = update.int64('chat_id');
        final amount = ChatRevenueAmount.fromJson(update.obj('revenue_amount'));
        if (chatId == null || amount == null) return;
        _chatAmount[chatId] = amount;
        notifyListeners();
      case 'updateTonRevenueStatus':
        final status = TonRevenueStatus.fromJson(update.obj('status'));
        if (status == null) return;
        _tonStatus = status;
        notifyListeners();
      case 'updateAuthorizationState':
        final state = update.obj('authorization_state')?.type;
        if (state == 'authorizationStateReady') {
          unawaited(refreshTon());
        } else if (state == 'authorizationStateClosed' ||
            state == 'authorizationStateLoggingOut') {
          reset();
        }
    }
  }

  Future<void> refreshTon({bool refresh = false}) =>
      _ensureRead('ton', 0, _loadTon, refresh: refresh);

  Future<void> _loadTon() async {
    final slot = TdClient.shared.activeSlot, generation = _generation;
    final client = TdClient.shared.clientId(slot);
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) {
      if (TdClient.shared.activeSlot != slot ||
          _generation != generation ||
          client == null)
        return Future.error(StateError('Stale revenue read'));
      return TdClient.shared.queryTo(request, client);
    }

    bool current() =>
        TdClient.shared.activeSlot == slot && _generation == generation;
    ensureStarted();
    try {
      final res = await query({
        '@type': 'getTonRevenueStatistics',
        'is_dark': false,
      });
      if (!current()) return;
      final status = TonRevenueStatus.fromJson(res.obj('status'));
      if (status != null) {
        _tonStatus = status;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Bot / channel TON revenue balance via the fork extension
  /// `getPeerTonRevenueStatistics`. Silent on failure (old tdjson without the
  /// method → the TON page falls back to its unavailable state).
  Future<void> refreshBotTon(
    int ownerId, {
    bool isChat = false,
    bool refresh = false,
  }) => _ensureRead(
    isChat ? 'chatTon' : 'botTon',
    ownerId,
    () => _loadBotTon(ownerId, isChat: isChat),
    refresh: refresh,
  );

  Future<void> _loadBotTon(int ownerId, {required bool isChat}) async {
    final slot = TdClient.shared.activeSlot, generation = _generation;
    final client = TdClient.shared.clientId(slot);
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) {
      if (TdClient.shared.activeSlot != slot ||
          _generation != generation ||
          client == null)
        return Future.error(StateError('Stale revenue read'));
      return TdClient.shared.queryTo(request, client);
    }

    bool current() =>
        TdClient.shared.activeSlot == slot && _generation == generation;
    ensureStarted();
    final owner = isChat
        ? {'@type': 'messageSenderChat', 'chat_id': ownerId}
        : {'@type': 'messageSenderUser', 'user_id': ownerId};
    try {
      final res = await query(
        MonetizationApi.peerTonRevenueStatisticsRequest(
          owner: owner,
          isDark: false,
        ),
      );
      if (!current()) return;
      final stats = TonRevenueStatistics.fromJson(res);
      final status = stats?.status;
      if (status != null) {
        _botTonStatus[ownerId] = status;
        notifyListeners();
      }
    } catch (_) {}
  }

  static int? _senderId(Map<String, dynamic>? sender) {
    if (sender == null) return null;
    return switch (sender.type) {
      'messageSenderUser' => sender.int64('user_id'),
      'messageSenderChat' => sender.int64('chat_id'),
      _ => null,
    };
  }
}
