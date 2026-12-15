import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../chat/conversation_history_repository.dart';
import '../../chat/conversation_session_controller.dart';
import '../../notifications/notification_controller.dart';
import '../../plus/plus_entitlement_store.dart';
import '../../plus/plus_identity_service.dart';
import '../../settings/app_lock_controller.dart';
import '../../settings/keyword_blocker.dart';
import '../../tdlib/chat_membership.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import 'cloud.dart';
import 'events.dart';
import 'rank.dart';
import 'rule.dart';
import 'store.dart';

part 'scan.dart';

bool get discoveryLocked =>
    AppLockController.shared.locked || AppLockController.shared.decoyMode;

class Discovery extends ChangeNotifier {
  static final shared = Discovery._();
  Discovery._();
  final td = TdClient.shared;
  int _generation = 0;
  DiscoverySession? _session;
  DiscoverySession? get current => _session?.valid == true ? _session : null;
  @visibleForTesting
  void useTestSession(DiscoverySession? value) {
    _session = value;
    notifyListeners();
  }

  void start() {
    td.onAuthorizationReady.listen((s) {
      if (s == td.activeSlot) _bind();
    });
    td.onActiveClientChanged.listen((_) => _bind());
    td.onClientCreated.listen((_) => _bind());
    td.onSlotRemoved.listen(_remove);
    AppLockController.shared.addListener(_bind);
    PlusEntitlementStore.shared.addListener(() => current?.configure());
    KeywordBlocker.shared.addListener(() => current?.invalidate());
    td
        .subscribe(
          types: const {
            'updateAuthorizationState',
            'updateConnectionState',
            'updateChatBlockList',
            'updateSupergroup',
            'updateBasicGroup',
            'updateNewChat',
            'updateChatPosition',
            'updateChatHasProtectedContent',
            'updateChatNotificationSettings',
            'updateNewMessage',
            'updateMessageContent',
            'updateMessageEdited',
            'updateDeleteMessages',
          },
        )
        .listen((u) {
          if (u.type == 'updateAuthorizationState') {
            _bind();
            return;
          }
          current?.update(u);
        });
    _bind();
  }

  Future<void> _remove(int slot) async {
    if (_session?.slot == slot) unawaited(_bind());
    try {
      final dir = Directory(
        '${(await getApplicationSupportDirectory()).path}/discovery/$slot',
      );
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  Future<void> _bind() async {
    if (current != null) return;
    final generation = ++_generation;
    _session?.close();
    _session = null;
    notifyListeners();
    final slot = td.activeSlot, client = td.clientId(td.activeSlot);
    if (client == null ||
        discoveryLocked ||
        !td.isActiveAccountReady ||
        td.isTransientSlot(slot)) {
      return;
    }
    bool valid() =>
        _generation == generation &&
        !discoveryLocked &&
        td.isClientActiveForSlot(slot, client) &&
        td.isClientReady(client);
    try {
      final me = (await td.queryTo({'@type': 'getMe'}, client)).int64('id');
      if (me == null || !valid()) return;
      final dir = Directory(
        '${(await getApplicationSupportDirectory()).path}/discovery/$slot',
      );
      await dir.create(recursive: true);
      if (!valid()) return;
      final store = DiscoveryStore(
        sqlite3.open('${dir.path}/$me.sqlite'),
        '$me',
      );
      _session = DiscoverySession(slot, client, store, valid, notifyListeners)
        ..start();
      notifyListeners();
    } catch (_) {
      if (valid()) Timer(const Duration(seconds: 15), _bind);
    }
  }
}

class DiscoverySession {
  final int slot, client;
  final DiscoveryStore store;
  final bool Function() _valid;
  final VoidCallback changed;
  final Future<Json> Function(Json)? read;
  final ConversationHistoryRepository historyRepository;
  DiscoverySession(
    this.slot,
    this.client,
    this.store,
    this._valid,
    this.changed, {
    this.read,
    ConversationHistoryRepository? repository,
  }) : historyRepository = repository ?? ConversationHistoryRepository.shared;
  bool get valid => !_closed && _valid();
  bool _closed = false;
  final Map<int, ChatSummary> sources = {};
  final blockedSenders = <int>{};
  bool filtersReady = false;
  bool hiddenMessage(ChatMessage message) =>
      !filtersReady ||
      message.excludedFromDiscovery ||
      blockedSenders.contains(message.senderId) ||
      KeywordBlocker.shared.matchesMessage(message);
  final _newest = <int, int>{};
  final _invalidMessages = <(int, int)>{};
  bool deleted(int chat, int message) =>
      _invalidMessages.contains((chat, message));
  int sourceRevision(int chat) => _mutations[chat] ?? 0;
  bool _delivering = false;
  bool checkingFilters = false;
  int filterGeneration = 0;
  bool online = true;
  bool catchingUp = true;
  final Map<int, int> groupIds = {};
  final timedOut = <String>{};
  final Map<int, int> _mutations = {};
  final _pending = <int>{};
  final _edits = <(int, int)>{};
  final _seenLive = <(int, int)>{};
  final _historical = <(int, String)>{};
  final _known = <int>{};
  final _historyPage = <(int, String), int>{};
  int revision = 0;
  List<DiscoveryRule> rules = [], active = [];
  bool get plus => PlusEntitlementStore.shared.active;
  bool get cloudAllowed =>
      PlusEntitlementStore.shared.canSyncDiscovery(store.owner) &&
      PlusIdentityService.shared.telegramId == store.owner;
  bool get enabled => valid && store.get('sync') == 1;
  Timer? _pulse, _wake, _sync, _signal;
  bool _working = false, _listing = false, syncing = false, failed = false;
  bool get scanning => _working || _listing;
  bool get hideMuted => store.item('prefs:feed')?['hideMuted'] == true;
  Set<int> get muted =>
      DiscoveryRule.ids(store.item('prefs:feed')?['muteSources'] ?? []);
  void prefs(bool hide, Set<int> excluded) {
    store.put('prefs:feed', {
      'hideMuted': hide,
      'muteSources': excluded.map((n) => '$n').toList(),
    });
    dirty();
    signal();
  }

  void start() {
    configure();
    Timer(const Duration(milliseconds: 900), () {
      if (valid) {
        refreshFilters();
        discover();
      }
    });
    _pulse = Timer.periodic(const Duration(minutes: 1), (_) {
      if (valid) {
        sync();
        deliver();
        if (_pending.isNotEmpty) wake();
      }
    });
  }

  void close() {
    _closed = true;
    _pulse?.cancel();
    _wake?.cancel();
    _sync?.cancel();
    _signal?.cancel();
    store.db.close();
  }

  void signal() {
    if (valid) {
      _signal ??= Timer(const Duration(milliseconds: 150), () {
        _signal = null;
        if (valid) changed();
      });
    }
  }

  void dirty() {
    _sync?.cancel();
    if (enabled) _sync = Timer(const Duration(seconds: 2), sync);
  }

  void configure() {
    if (!valid) return;
    final old = {for (final r in active) r.id: jsonEncode(r.data)};
    rules = store.rules;
    active = entitled(rules, plus, store.usage);
    final next = {for (final r in active) r.id: jsonEncode(r.data)};
    if (!mapEquals(old, next)) {
      revision++;
      _historyPage.clear();
      _pending.addAll(sources.keys);
      for (final r in active) {
        if (old[r.id] != next[r.id]) {
          for (final chat in r.sources) {
            _pending.add(chat);
          }
        }
      }
      wake();
    }
    dirty();
    signal();
  }

  bool fits(DiscoveryRule r) {
    if (!r.enabled) return true;
    return (plus || !r.advanced) &&
        active.where((x) => x.series == r.series && x.id != r.id).length <
            (plus ? (r.series ? 100 : 30) : 3);
  }

  void save(DiscoveryRule r, AlertMode mode, int hour) {
    if (!valid || !fits(r)) throw StateError('discovery_quota');
    final old = store.item(r.id);
    final now = discoveryNow();
    store.transaction(() {
      store.put(r.id, r.data);
      store.set('alert:${r.id}', mode.index);
      store.set('hour:${r.id}', hour);
      store.set('since:${r.id}', now);
      store.set('used:${r.id}', now);
      if (old != null &&
          jsonEncode({...old, 'paused': r.paused, 'archived': r.archived}) !=
              jsonEncode(r.data)) {
        store.db.execute('DELETE FROM hits WHERE rule=?', [r.id]);
        store.db.execute("DELETE FROM local WHERE k LIKE ?", [
          'indexed:${r.id}:%',
        ]);
      }
    });
    timedOut.remove(r.id);
    if (old == null) {
      eventOnce(
        r.series ? DiscoveryEvent.seriesCreate : DiscoveryEvent.radarCreate,
      );
    }
    configure();
  }

  void eventOnce(DiscoveryEvent event) {
    final key = 'logged:${event.name}';
    if (store.get(key) == 0) {
      store.set(key, 1);
      unawaited(logDiscovery(event));
    }
  }

  void delete(String id) {
    store.put(id, null);
    configure();
  }

  void invalidate() {
    revision++;
    _pending.addAll(sources.keys);
    store.db.execute("DELETE FROM local WHERE k LIKE 'indexed:%'");
    _historical.clear();
    wake();
    signal();
  }

  void resetInterest() {
    store.db.execute(
      "DELETE FROM local WHERE k LIKE 'seen:%' OR k LIKE 'affinity:%' OR k LIKE 'chatview:%' OR k LIKE 'topic:%'",
    );
    signal();
  }

  void dwell(
    int chat,
    int id, {
    ChatMessage? message,
    bool action = false,
    bool feed = true,
  }) {
    if (!valid || !filtersReady || !sources.containsKey(chat)) return;
    if (deleted(chat, id) ||
        message != null &&
            (message.id != id ||
                message.chatId != chat ||
                message.isOutgoing ||
                message.isService ||
                hiddenMessage(message))) {
      return;
    }
    final seen = feed ? 'seen:$chat:$id' : 'chatview:$chat:$id';
    if (!action && store.get(seen) != 0) return;
    final topics = message == null
        ? const <String>{}
        : topicSignals(discoveryText(message));
    store.transaction(() {
      store.set(seen, discoveryNow());
      final k = 'affinity:$chat';
      store.set(k, min(60, store.get(k) + (action ? 6 : 1)));
      for (final key in topics) {
        store.set(key, min(12, store.get(key) + (action ? 3 : 1)));
      }
      if (topics.isNotEmpty) {
        store.db.execute(
          "DELETE FROM local WHERE rowid IN (SELECT rowid FROM local WHERE k GLOB 'topic:*' ORDER BY rowid DESC LIMIT -1 OFFSET 512)",
        );
      }
    });
    if (store.get('prune') < discoveryNow() - 86400000) {
      store.set('prune', discoveryNow());
      store.db.execute(
        "DELETE FROM local WHERE (k LIKE 'seen:%' OR k LIKE 'chatview:%' OR k LIKE 'opened:%') AND v<?",
        [discoveryNow() - 90 * 86400000],
      );
    }
  }

  bool tracks(int chat, int msg) {
    if (!valid || !sources.containsKey(chat) || !active.any((r) => r.series)) {
      return false;
    }
    return store.db
        .select(
          "SELECT rule FROM hits WHERE chat=? AND msg=? AND hidden=0 AND rule LIKE 'series:%'",
          [chat, msg],
        )
        .any((row) => active.any((r) => r.id == row['rule']));
  }

  Json? playback(int chat, int msg) => store.item('progress:$chat:$msg');
  void progress(
    int chat,
    int msg,
    int position,
    int duration, {
    bool? watched,
  }) {
    if (!tracks(chat, msg)) return;
    final old = playback(chat, msg);
    if (watched == null && position < 3000 && duration - position > 8000) {
      return;
    }
    final done = watched ?? (duration > 0 && duration - position <= 8000);
    final now = discoveryNow();
    final data = {
      'position': done ? duration : position,
      'duration': duration,
      'watched': done,
      'updated': now,
      'rewind': watched == false ? now : old?['rewind'] ?? 0,
    };
    store.put(
      'progress:$chat:$msg',
      old == null ? data : mergePlayback(data, old),
    );
    dirty();
    signal();
  }

  bool cleared = false;
  Future<void> sync({bool clear = false}) async {
    if (clear) cleared = false;
    if (!valid || syncing || !cloudAllowed || (!enabled && !clear)) return;
    syncing = true;
    failed = false;
    signal();
    try {
      for (
        var i = 0;
        i < 30 && valid && cloudAllowed && (clear || enabled);
        i++
      ) {
        final req = store.request(clear: clear);
        if (clear && req['epoch'] == 0) req['clear'] = false;
        final response = await DiscoveryCloud.exchange(
          store.owner,
          req,
          isCurrent: () => valid && cloudAllowed && (clear || enabled),
        );
        if (!valid || !cloudAllowed || !clear && !enabled) return;
        if (clear && req['epoch'] == 0) {
          store.set('epoch', response['epoch']);
          continue;
        }
        store.apply(req, response);
        if ((response['records'] as List).isNotEmpty ||
            (response['results'] as List).isNotEmpty) {
          configure();
          _sync?.cancel();
        }
        if (clear) {
          cleared =
              response['reset'] == true &&
              response['cursor'] == 0 &&
              (response['records'] as List).isEmpty &&
              response['epoch'] != req['epoch'];
          if (cleared) store.resetCloud();
          break;
        }
        if (response['more'] != true &&
            (store.request()['changes'] as List).isEmpty) {
          break;
        }
      }
    } catch (_) {
      failed = true;
    } finally {
      syncing = false;
      signal();
    }
  }
}
