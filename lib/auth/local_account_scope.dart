import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_client.dart';
import '../ai/client/client_store.dart';

/// Local account slots are persisted and monotonically allocated by TDLib.
/// They survive restart and are never reused for a later login.
class LocalAccountScope extends ChangeNotifier {
  LocalAccountScope._();
  static final shared = LocalAccountScope._();

  @visibleForTesting
  LocalAccountScope.forTesting(SharedPreferences prefs, int slot) {
    _prefs = prefs;
    _slot = slot;
  }

  SharedPreferences? _prefs;
  int _slot = 0;
  StreamSubscription<int>? _changes;
  StreamSubscription<int>? _created;
  int get slot => _slot;
  int revision = 0;

  void initialize(SharedPreferences prefs) {
    if (identical(_prefs, prefs)) return;
    _prefs = prefs;
    unawaited(AccountAiVault.retryCleanup(prefs));
    _slot = prefs.getInt('drachma.activeSlot') ?? TdClient.shared.activeSlot;
    _changes ??= TdClient.shared.onActiveClientChanged.listen((_) {
      activate(TdClient.shared.activeSlot);
    });
    _created ??= TdClient.shared.onClientCreated.listen((_) {
      activate(TdClient.shared.activeSlot);
    });
  }

  void activate(int slot) {
    if (_slot == slot) return;
    _slot = slot;
    revision++;
    notifyListeners();
  }

  String key(String prefix) => '$prefix.account.$_slot';

  String? read(String prefix, {List<String> legacyKeys = const []}) {
    final prefs = _prefs!;
    final scoped = prefs.getString(key(prefix));
    if (scoped != null) return scoped;
    // A mixed legacy dataset cannot safely be assigned to any one account.
    // Preserve it untouched. Only an unambiguous single-account upgrade may
    // claim the legacy dataset, once, for that original local slot.
    const ownerKey = 'navo.localData.legacyOwnerSlot';
    var owner = prefs.getInt(ownerKey);
    final slots = prefs.getStringList('drachma.accountSlots');
    if (owner == null) {
      // Persist an ambiguous decision too. Removing an account later must not
      // retroactively make an originally mixed legacy dataset look unambiguous.
      owner = slots?.length == 1 && slots!.single == '$_slot' ? _slot : -1;
      unawaited(prefs.setInt(ownerKey, owner));
    }
    if (owner != _slot) return null;
    for (final legacy in [prefix, ...legacyKeys]) {
      final value = prefs.getString(legacy);
      if (value != null) {
        unawaited(prefs.setString(key(prefix), value));
        return value;
      }
    }
    return null;
  }

  static const dataPrefixes = [
    'navo.groupCallBanner.dismissed.v2',
    'navo.readLater.items',
    'navo.joinRequests.dismissed',
    'ai.memory.v1',
    'ai.smartReply.tone',
    'ai.smartReply.kb.v1',
    'ai.telegram.settings.v1',
    'ai.telegram.records.v1',
    'ai.smartReply.tone',
    'ai.smartReply.kb.v1',
    'chat.tools.v1',
    'ai.personal.enabled',
    'ai.personal.manual.v1',
    'ai.personal.paused',
    'ai.personal.limit',
    'ai.personal.configured',
    'ai.personal.reply',
    'ai.personal.mode',
    'ai.usage.date',
    'ai.usage.chars',
    'ai.usage.requests',
    'summary.cache.v2',
    'ai.briefing.cache.v1',
    'ai.semantic.indexedChats.v1',
    'ai.smartReply.chatPrefs.v1',
  ];

  Future<void> clearSlot(int slot) async {
    final prefs = _prefs;
    if (prefs == null) return;
    if (identical(this, shared)) await AccountAiVault.removeSlot(slot, prefs);
    if (prefs.containsKey('ai.personal.configured.account.$slot')) {
      try {
        await const FlutterSecureStorage().delete(
          key: 'ai.personal.account.$slot',
        );
      } catch (_) {}
    }
    for (final prefix in dataPrefixes) {
      await prefs.remove('$prefix.account.$slot');
    }
    if (prefs.getInt('navo.localData.legacyOwnerSlot') == slot) {
      for (final prefix in [...dataPrefixes, 'summary.cache']) {
        await prefs.remove(prefix);
      }
    }
    if (slot == _slot) {
      revision++;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _changes?.cancel();
    _created?.cancel();
    super.dispose();
  }
}

mixin AccountScopedLocalData on ChangeNotifier {
  late LocalAccountScope accountScope;
  VoidCallback? _scopeReload;

  void bindAccountScope(
    SharedPreferences prefs,
    VoidCallback reload, {
    LocalAccountScope? scope,
  }) {
    if (_scopeReload != null) accountScope.removeListener(_scopeReload!);
    accountScope = scope ?? LocalAccountScope.shared;
    if (scope == null) accountScope.initialize(prefs);
    _scopeReload = () {
      reload();
      notifyListeners();
    };
    accountScope.addListener(_scopeReload!);
  }

  @override
  void dispose() {
    if (_scopeReload != null) accountScope.removeListener(_scopeReload!);
    super.dispose();
  }
}
