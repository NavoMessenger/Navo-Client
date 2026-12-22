import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'live_location_device.dart';

typedef _Login = ({int slot, int user, int session, int loginDate});

/// No coordinates, display names, or Telegram credentials are journaled.
/// Binding the login date as well as the session ID covers a zero current ID.
class LiveLocationShare {
  LiveLocationShare._(
    this._login,
    this.chatId,
    this.messageId,
    this.period,
    this._end, {
    this.pendingStop = false,
    this._sending = false,
  });

  final _Login _login;
  int get slot => _login.slot;
  final int chatId;
  int messageId, period;
  int _end;
  int _radius = 0;
  bool pendingStop;
  bool _sending, _verified = false, _editing = false, _stopping = false;
  bool _failed = false;
  DateTime? _lastEdit;
  bool get infinite => period == MessageLocation.forever;

  int remaining(DateTime now) => infinite
      ? MessageLocation.forever
      : math.max(0, (_end - now.millisecondsSinceEpoch + 999) ~/ 1000);

  String _encode() => jsonEncode({
    'slot': slot,
    'user': _login.user,
    'session': _login.session,
    'date': _login.loginDate,
    'chat': chatId,
    'message': messageId,
    'period': period,
    'end': _end,
    'stop': pendingStop,
    'sending': _sending,
  });

  static LiveLocationShare? _decode(String data) {
    try {
      final m = jsonDecode(data) as TdObject;
      return LiveLocationShare._(
        (
          slot: m.integer('slot')!,
          user: m.int64('user')!,
          session: m.int64('session')!,
          loginDate: m.integer('date')!,
        ),
        m.int64('chat')!,
        m.int64('message')!,
        m.integer('period')!,
        m.int64('end')!,
        pendingStop: m.boolean('stop')!,
        sending: m.boolean('sending')!,
      );
    } catch (_) {
      return null;
    }
  }
}

/// An active list is evidence for an existing local grant, never permission
/// to publish for an unknown sender, an imported session or a reused slot.
class LiveLocationService extends ChangeNotifier with WidgetsBindingObserver {
  LiveLocationService(this._td, this._device, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static final shared = LiveLocationService(
    TdClient.shared,
    const LiveLocationDevice(),
  );
  static const periods = [900, 3600, 28800, MessageLocation.forever];
  static const _key = 'navo.liveLocation.v1';
  final TdClient _td;
  final LiveLocationDevice _device;
  final DateTime Function() _now;
  final _shares = <LiveLocationShare>[];
  final _logins = <int, _Login>{};
  final _bindings = <int, Future<_Login?>>{};
  final _epochs = <int, int>{};
  final _loggingOut = <int>{};
  final _active = <int, Map<(int, int), TdObject>>{};
  StreamSubscription<TdScopedUpdate>? _subscription;
  StreamSubscription<LiveLocationFix>? _stream;
  Timer? _timer, _expiry;
  SharedPreferences? _prefs;
  Timer? _saveRetry;
  Future<void> _writes = Future.value();
  bool _saveFailed = false;
  bool get saveFailed => _saveFailed;
  @visibleForTesting
  Future<bool> Function(String, List<String>)? persistForTesting;

  bool _checking = false, _paused = false;
  DateTime? _lastFix;
  int _watchGeneration = 0;

  List<LiveLocationShare> get shares => List.unmodifiable(_shares);

  LiveLocationShare? find(int slot, int chat, int message) => _shares
      .where(
        (s) => s.slot == slot && s.chatId == chat && s.messageId == message,
      )
      .firstOrNull;

  void start(SharedPreferences prefs) {
    if (_prefs != null) return;
    _prefs = prefs;
    for (final line in prefs.getStringList(_key) ?? const <String>[]) {
      final s = LiveLocationShare._decode(line);
      // TDLib reassigns unsent IDs when it replays its binlog. Never
      // publish to or cancel an unrelated message by a pre-restart ID.
      if (s != null &&
          !s._sending &&
          (s.remaining(_now()) > 0 || s.pendingStop) &&
          find(s.slot, s.chatId, s.messageId) == null) {
        if (s.remaining(_now()) == 0) s.pendingStop = true;
        _shares.add(s);
      }
    }
    _td.beforeLocationLogout = _beforeLogout;
    _td.onLocationSlotRemoved = _removeSlot;
    WidgetsBinding.instance.addObserver(this);
    _subscription = _td
        .subscribeAll(
          types: const {
            'updateAuthorizationState',
            'updateConnectionState',
            'updateActiveLiveLocationMessages',
            'updateMessageContent',
            'updateDeleteMessages',
            'updateMessageSendSucceeded',
            'updateMessageSendFailed',
          },
        )
        .listen(_update);
    if (_shares.isNotEmpty) _changed();
  }

  void close() {
    if (_prefs == null) return;
    _saveRetry?.cancel();
    _prefs = null;
    _td.beforeLocationLogout = null;
    _td.onLocationSlotRemoved = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    _subscription = null;
    _timer?.cancel();
    _timer = null;
    _expiry?.cancel();
    _release();
    _bindings.clear();
    _logins.clear();
    _active.clear();
    _shares.clear();
  }

  bool _ready(int slot, int cid) =>
      _prefs != null &&
      !_td.isShuttingDown &&
      _td.clientId(slot) == cid &&
      _td.isClientReady(cid) &&
      !_td.isTransientSlot(slot);
  bool _online(int cid) =>
      _td.latestConnectionStateType(cid) == 'connectionStateReady';

  int? _bound(LiveLocationShare s) {
    final cid = _td.clientId(s.slot);
    if (cid == null ||
        !_ready(s.slot, cid) ||
        _logins[cid] != s._login ||
        !_shares.contains(s)) {
      return null;
    }
    return cid;
  }

  int remaining(LiveLocationShare s) => s.remaining(_now());

  // Keep a running foreground service through transient network loss. No fix
  // is cached or dispatched while offline. A stop still cancels immediately.
  bool _tracking(LiveLocationShare s) {
    final cid = _bound(s);
    return cid != null &&
        s._verified &&
        !s.pendingStop &&
        !_loggingOut.contains(cid) &&
        s.remaining(_now()) > 0;
  }

  bool _canEdit(LiveLocationShare s) =>
      _tracking(s) && !s._sending && _online(_bound(s)!);

  bool paused(LiveLocationShare s) =>
      !_canEdit(s) ||
      _paused ||
      s._failed ||
      (_lastFix != null &&
          _now().difference(_lastFix!) > const Duration(minutes: 2));

  Future<_Login?> _bind(int slot, int cid) {
    if (!_ready(slot, cid) || !_online(cid)) return Future.value();
    if (_logins[cid] case final existing?) return Future.value(existing);
    final epoch = _epochs[cid] ?? 0;
    return _bindings.putIfAbsent(
      cid,
      () => _identify(slot, cid, epoch).whenComplete(() {
        if ((_epochs[cid] ?? 0) == epoch) _bindings.remove(cid);
      }),
    );
  }

  Future<_Login?> _identify(int slot, int cid, int epoch) async {
    bool valid() => _ready(slot, cid) && (_epochs[cid] ?? 0) == epoch;
    try {
      final me = await _td.queryTo(
        {'@type': 'getMe'},
        cid,
        refresh: true,
        timeout: const Duration(seconds: 5),
      );
      if (!valid()) return null;
      final sessions = await _td.queryTo(
        {'@type': 'getActiveSessions'},
        cid,
        timeout: const Duration(seconds: 8),
      );
      if (!valid()) return null;
      final current = sessions
          .objects('sessions')
          ?.where((s) => s.boolean('is_current') == true)
          .firstOrNull;
      final login = (
        slot: slot,
        user: me.int64('id')!,
        session: current!.int64('id')!,
        loginDate: current.integer('log_in_date')!,
      );
      if (login.user <= 0 || login.loginDate <= 0) return null;
      _logins[cid] = login;
      _shares.removeWhere((s) => s.slot == slot && s._login != login);
      _reconcile(slot, cid);
      return login;
    } catch (_) {
      return null;
    }
  }

  /// Called only after the chat, duration and background behavior are confirmed.
  /// Use a fresh GPS fix, never a pin dragged to another location.
  Future<bool> send({
    required int slot,
    required int clientId,
    required int userId,
    required int chatId,
    required int seconds,
    required TdObject? Function(TdObject content) buildRequest,
  }) async {
    if (!periods.contains(seconds)) return false;
    final epoch = _epochs[clientId] ?? 0;
    final login = await _bind(slot, clientId);
    if (login == null || login.user != userId) return false;
    bool valid() =>
        (_epochs[clientId] ?? 0) == epoch &&
        _ready(slot, clientId) &&
        _logins[clientId] == login &&
        !_loggingOut.contains(clientId) &&
        _online(clientId) &&
        _td.isClientActiveForSlot(slot, clientId);
    try {
      if (!valid() ||
          await _device.check() != LiveLocationAccess.granted ||
          !valid()) {
        return false;
      }
      final fix = await _device.current();
      if (!valid() || !fix.usable(_now())) return false;
      final request = buildRequest({
        '@type': 'inputMessageLiveLocation',
        'location': fix.payload(seconds),
      });
      if (request == null || request.int64('chat_id') != chatId || !valid()) {
        return false;
      }
      final m = await _td.queryTo(request, clientId);
      if (!_ready(slot, clientId) ||
          _logins[clientId] != login ||
          m.int64('chat_id') != chatId ||
          m.obj('sending_state')?.type == 'messageSendingStateFailed') {
        return false;
      }
      final s = LiveLocationShare._(
        login,
        chatId,
        m.int64('id')!,
        seconds,
        _now().millisecondsSinceEpoch + seconds * 1000,
        sending: m.obj('sending_state') != null,
      );
      _shares.add(s);
      // The local grant permits foreground capture immediately. Publication
      // stays blocked until the message has its final ID.
      if (s._sending) {
        s._verified = true;
      } else {
        _apply(s, m.obj('content'));
      }
      if ((_epochs[clientId] ?? 0) != epoch) {
        await stop(s);
        return false;
      }
      _changed();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _invalidate(int slot, int cid) {
    _epochs[cid] = (_epochs[cid] ?? 0) + 1;
    unawaited(_bindings.remove(cid));
    _active.remove(cid);
    _logins.remove(cid);
    for (final s in _shares.where((s) => s.slot == slot)) {
      s._verified = false;
    }
    if (_shares.isNotEmpty) _changed(persist: false);
  }

  void _removeSlot(int slot) {
    final cid = _td.clientId(slot);
    if (cid != null) _invalidate(slot, cid);
    final old = _shares.length;
    _shares.removeWhere((s) => s.slot == slot);
    if (old != _shares.length) _changed();
  }

  void _update(TdScopedUpdate event) {
    final slot = event.slot, cid = event.clientId, u = event.update;
    if (_td.clientId(slot) != cid || _prefs == null) return;
    final chat = u.int64('chat_id');
    switch (u.type) {
      case 'updateAuthorizationState':
        final state = u.obj('authorization_state')?.type;
        if (state == 'authorizationStateLoggingOut' ||
            state == 'authorizationStateWaitPhoneNumber') {
          _removeSlot(slot);
          return;
        }
        if (state == 'authorizationStateClosed' ||
            state == 'authorizationStateClosing') {
          _invalidate(slot, cid);
          return;
        }
        if (state == 'authorizationStateReady') _recover(slot, cid);
      case 'updateConnectionState':
        _recover(slot, cid);
      case 'updateActiveLiveLocationMessages':
        if (!_shares.any((s) => s.slot == slot)) return;
        _active[cid] = {
          for (final m in u.objects('messages') ?? const <TdObject>[])
            if (m.boolean('is_outgoing') == true &&
                m.int64('chat_id') != null &&
                m.int64('id') != null)
              (m.int64('chat_id')!, m.int64('id')!): m,
        };
        if (_logins[cid] != null) {
          _reconcile(slot, cid);
        } else {
          _recover(slot, cid);
        }
      case 'updateMessageContent':
        if (_shares.isEmpty || chat == null) return;
        final s = find(slot, chat, u.int64('message_id') ?? 0);
        if (s == null || _bound(s) != cid || !s._verified) return;
        final oldEnd = s._end, oldPeriod = s.period;
        _apply(s, u.obj('new_content'));
        if (s._end != oldEnd || s.period != oldPeriod || !_shares.contains(s)) {
          _changed();
        }
      case 'updateDeleteMessages':
        if (_shares.isEmpty || u.boolean('is_permanent') != true) return;
        final ids = u.int64Array('message_ids') ?? [];
        final old = _shares.length;
        _shares.removeWhere(
          (s) =>
              s.slot == slot && s.chatId == chat && ids.contains(s.messageId),
        );
        if (_shares.length != old) _changed();
      case 'updateMessageSendSucceeded':
      case 'updateMessageSendFailed':
        if (_shares.isEmpty) return;
        final m = u.obj('message');
        if (m == null) return;
        final s = find(
          slot,
          m.int64('chat_id') ?? 0,
          u.int64('old_message_id') ?? 0,
        );
        if (s == null || !s._sending) return;
        if (u.type == 'updateMessageSendFailed') {
          _shares.remove(s);
        } else {
          s.messageId = m.int64('id')!;
          s._sending = false;
          _apply(s, m.obj('content'));
          if (s.pendingStop) unawaited(_tryStop(s));
        }
        _changed();
    }
  }

  void _recover(int slot, int cid) {
    if (!_shares.any((s) => s.slot == slot)) return;
    if (_logins[cid] == null) {
      unawaited(_bind(slot, cid));
    } else if (_online(cid)) {
      for (final s
          in _shares.where((s) => s.slot == slot && s.pendingStop).toList()) {
        unawaited(_tryStop(s));
      }
    }
    _changed(persist: false);
  }

  void _reconcile(int slot, int cid) {
    final messages = _active.remove(cid);
    for (final s in _shares.where((s) => s.slot == slot).toList()) {
      if (s.pendingStop) {
        unawaited(_tryStop(s));
      } else if (messages != null && !s._sending) {
        _apply(s, messages[(s.chatId, s.messageId)]?.obj('content'));
      } else if (!s._verified) {
        // The pinned TDLib can omit an empty active list during startup.
        // A lookup may revoke an old grant, never authorize a new stream.
        unawaited(_verifyEnded(s, cid));
      }
    }
    _changed();
  }

  void _apply(LiveLocationShare s, TdObject? content, {int? approvedPeriod}) {
    final location = content?.obj('location');
    final period = location?.integer('live_period') ?? 0;
    final left = content?.integer('expires_in') ?? 0;
    if (content?.type != 'messageLiveLocation' ||
        left <= 0 ||
        period <= 0 ||
        (!s.pendingStop && s.remaining(_now()) == 0)) {
      _shares.remove(s);
      return;
    }
    // TDLib won't send an update as expires_in ticks. Never move an existing
    // deadline forward for repeated snapshots or a reconnect.
    final revised =
        _now().millisecondsSinceEpoch + math.min(period, left) * 1000;
    // A second device can extend the same message, including to forever.
    // Only a response to a local extension may raise this device's limit.
    if (period == approvedPeriod && period > s.period) {
      s._end = math.min(revised, s._end + (period - s.period) * 1000);
      s.period = period;
    } else if (period <= s.period) {
      s._end = math.min(revised, s._end);
      s.period = period;
    }
    s._radius = location?.integer('proximity_alert_radius') ?? 0;
    s._verified = true;
  }

  Future<void> stop(LiveLocationShare s) async {
    if (!_shares.contains(s)) return;
    // Fence location callbacks synchronously, before disk or network work.
    s.pendingStop = true;
    _changed(persist: false);
    await Future.wait([_save(), _tryStop(s)]);
  }

  Future<void> _tryStop(LiveLocationShare s) async {
    final cid = _bound(s);
    if (cid == null ||
        !s.pendingStop ||
        s._stopping ||
        (!s._sending && !_online(cid)))
      return;
    s._stopping = true;
    final id = s.messageId;
    try {
      final reply = await _td.queryTo(
        s._sending
            ? {
                '@type': 'deleteMessages',
                'chat_id': s.chatId,
                'message_ids': [id],
                'revoke': true,
              }
            : _editRequest(s, null),
        cid,
        timeout: const Duration(seconds: 8),
      );
      if (_bound(s) == cid &&
          id == s.messageId &&
          (reply.type == 'ok' ||
              (reply.int64('chat_id') == s.chatId &&
                  reply.int64('id') == id &&
                  (reply.obj('content')?.integer('expires_in') ?? 0) == 0))) {
        _shares.remove(s);
        _changed();
      }
    } catch (_) {
      // A timeout may also mean the first request succeeded. Only inspect
      // the message or retry the stop. Never send a coordinate as a probe.
      if (_bound(s) != cid || id != s.messageId || !_online(cid)) return;
      await _verifyEnded(s, cid);
    } finally {
      s._stopping = false;
      if (id != s.messageId) unawaited(_tryStop(s));
    }
  }

  Future<void> _verifyEnded(LiveLocationShare s, int cid) async {
    final id = s.messageId;
    final pending = s.pendingStop;
    bool valid() =>
        _bound(s) == cid && id == s.messageId && (pending || !s._verified);
    try {
      final m = await _td.queryTo(
        {'@type': 'getMessage', 'chat_id': s.chatId, 'message_id': id},
        cid,
        refresh: true,
        timeout: const Duration(seconds: 5),
      );
      if (!valid() || m.int64('chat_id') != s.chatId || m.int64('id') != id) {
        return;
      }
      final content = m.obj('content');
      if (content == null || (content.integer('expires_in') ?? 0) > 0) {
        return;
      }
    } on TdError catch (error) {
      if (!valid() || error.code != 404) return;
    } catch (_) {
      return;
    }
    _shares.remove(s);
    _changed();
  }

  Future<void> _beforeLogout(int cid) async {
    // Invalidate an in-flight first GPS fix even before it has a message ID.
    _epochs[cid] = (_epochs[cid] ?? 0) + 1;
    unawaited(_bindings.remove(cid));
    final owned = _shares.where((s) => _td.clientId(s.slot) == cid).toList();
    if (owned.isEmpty) return;
    _loggingOut.add(cid);
    try {
      await Future.wait(owned.map(stop)).timeout(const Duration(seconds: 3));
    } catch (_) {
      // Best effort at the server; the local fence is already in effect.
    } finally {
      _loggingOut.remove(cid);
    }
  }

  TdObject _editRequest(LiveLocationShare s, TdObject? location) => {
    '@type': 'editMessageLiveLocation',
    'chat_id': s.chatId,
    'message_id': s.messageId,
    'reply_markup': null,
    'location': location,
  };

  Future<bool> extend(LiveLocationShare s, int seconds) async {
    if (!_canEdit(s) ||
        s.infinite ||
        !periods.contains(seconds) ||
        _td.activeSlot != s.slot ||
        s._editing) {
      return false;
    }
    final period = seconds == MessageLocation.forever
        ? seconds
        : s.period + seconds;
    if (period != MessageLocation.forever &&
        s.remaining(_now()) + seconds > 90 * 86400) {
      return false;
    }
    try {
      if (await _device.check() != LiveLocationAccess.granted || !_canEdit(s)) {
        return false;
      }
      final fix = await _device.current();
      if (_td.activeSlot != s.slot) return false;
      return await _edit(s, fix, period: period);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _edit(
    LiveLocationShare s,
    LiveLocationFix fix, {
    int? period,
  }) async {
    final cid = _bound(s);
    if (cid == null || !_canEdit(s) || s._editing || !fix.usable(_now())) {
      return false;
    }
    if (period == null &&
        s._lastEdit != null &&
        _now().difference(s._lastEdit!) < const Duration(seconds: 15)) {
      return false;
    }
    s._editing = true;
    s._lastEdit = _now();
    try {
      final m = await _td.queryTo(
        _editRequest(s, fix.payload(period ?? s.period, radius: s._radius)),
        cid,
        timeout: const Duration(seconds: 12),
      );
      if (_bound(s) != cid ||
          s.pendingStop ||
          m.int64('chat_id') != s.chatId ||
          m.int64('id') != s.messageId) {
        return false;
      }
      s._failed = false;
      final oldEnd = s._end, oldPeriod = s.period;
      _apply(s, m.obj('content'), approvedPeriod: period);
      _changed(
        persist:
            oldEnd != s._end || oldPeriod != s.period || !_shares.contains(s),
      );
      return _shares.contains(s) && (period == null || s.period == period);
    } catch (_) {
      if (_bound(s) == cid && !s.pendingStop) {
        s._failed = true;
        _changed(persist: false);
      }
      return false;
    } finally {
      s._editing = false;
    }
  }

  Future<void> _save() {
    final prefs = _prefs;
    if (prefs == null) return Future.value();
    final data = _shares.map((s) => s._encode()).toList();
    return _writes = _writes.then((_) async {
      var saved = false;
      try {
        saved = await (persistForTesting ?? prefs.setStringList)(_key, data);
      } catch (_) {
        /* A stop must still reach TDLib when storage fails. */
      }
      if (_prefs != prefs) return;
      _saveRetry?.cancel();
      if (!saved) {
        _saveRetry = Timer(
          const Duration(seconds: 3),
          () => unawaited(_save()),
        );
      }
      if (_saveFailed != !saved) {
        _saveFailed = !saved;
        notifyListeners();
      }
    });
  }

  void _changed({bool persist = true}) {
    if (_prefs == null) return;
    if (persist) unawaited(_save());
    if (_shares.isEmpty) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(const Duration(seconds: 15), (_) => _tick());
    }
    _expiry?.cancel();
    final deadlines = _shares
        .where((s) => !s.infinite && !s.pendingStop)
        .map((s) => s._end);
    if (deadlines.isNotEmpty) {
      _expiry = Timer(
        Duration(
          milliseconds:
              deadlines.reduce(math.min) - _now().millisecondsSinceEpoch,
        ),
        _expire,
      );
    }
    if (!_shares.any(_tracking)) {
      _release();
    } else if (_stream == null && !_checking && _shares.any(_tracking)) {
      unawaited(_checkDevice());
    }
    notifyListeners();
  }

  void _expire() {
    final old = _shares.length;
    final expiredPending = _shares
        .where((s) => s._sending && !s.pendingStop && s.remaining(_now()) == 0)
        .toList();
    for (final s in expiredPending) {
      unawaited(stop(s));
    }
    _shares.removeWhere(
      (s) =>
          (s.remaining(_now()) == 0 && !s.pendingStop) ||
          (_td.isStartupConfigurationReady &&
              _td.clientId(s.slot) == null &&
              !_td.configuredSlots.contains(s.slot)),
    );
    if (_shares.length != old) _changed();
  }

  void _tick() {
    if (_saveFailed) unawaited(_save());
    _expire();
    for (final s in _shares.toList()) {
      final cid = _td.clientId(s.slot);
      if (cid == null) continue;
      if (_logins[cid] == null) {
        unawaited(_bind(s.slot, cid));
      } else if (s.pendingStop) {
        unawaited(_tryStop(s));
      }
    }
    if (_shares.any(_tracking)) {
      unawaited(_checkDevice());
    } else {
      _release();
    }
    if (_shares.isNotEmpty) notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _shares.isNotEmpty) _tick();
  }

  void _release() {
    _watchGeneration++;
    unawaited(_stream?.cancel());
    _stream = null;
    _lastFix = null;
  }

  Future<void> _checkDevice() async {
    if (_checking) return;
    _checking = true;
    try {
      final access = await _device.check();
      if (!_shares.any(_tracking)) return;
      if (access != LiveLocationAccess.granted) {
        _suspend(access);
        return;
      }
      if (_stream != null) return;
      // Android disallows starting a new location foreground service from
      // the background. Existing user-started streams survive app switches.
      final state = WidgetsBinding.instance.lifecycleState;
      if ((Platform.isAndroid || Platform.isIOS) &&
          state != AppLifecycleState.resumed) {
        _paused = true;
        return;
      }
      final generation = ++_watchGeneration;
      _paused = false;
      _lastFix = _now();
      void failed() {
        if (generation == _watchGeneration) _suspend(LiveLocationAccess.paused);
      }

      _stream = _device.watch().listen(
        (fix) => unawaited(_onFix(fix, generation)),
        onError: (Object _) => failed(),
        onDone: failed,
        cancelOnError: true,
      );
    } catch (_) {
      _suspend(LiveLocationAccess.paused);
    } finally {
      _checking = false;
    }
  }

  void _suspend(LiveLocationAccess access) {
    _paused = true;
    _release();
    if (access == LiveLocationAccess.revoked) {
      for (final s in _shares.where((s) => !s.pendingStop).toList()) {
        unawaited(stop(s));
      }
    }
    if (_prefs != null) notifyListeners();
  }

  Future<void> _onFix(LiveLocationFix fix, int generation) async {
    if (generation != _watchGeneration) return;
    _expire();
    if (generation != _watchGeneration || !fix.usable(_now())) return;
    final targets = _shares
        .where(
          (s) =>
              _canEdit(s) &&
              !s._editing &&
              (s._lastEdit == null ||
                  _now().difference(s._lastEdit!) >=
                      const Duration(seconds: 15)),
        )
        .toList();
    if (targets.isEmpty) return;
    try {
      final access = await _device.check();
      if (generation != _watchGeneration) return;
      if (access != LiveLocationAccess.granted) {
        _suspend(access);
        return;
      }
      _lastFix = _now();
      for (final s in targets) {
        unawaited(_edit(s, fix));
      }
    } catch (_) {
      if (generation == _watchGeneration) _suspend(LiveLocationAccess.paused);
    }
  }
}
