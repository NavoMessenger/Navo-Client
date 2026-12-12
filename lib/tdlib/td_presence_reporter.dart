import 'dart:async';

import 'package:flutter/widgets.dart';

import 'json_helpers.dart';
import 'td_reports.dart';
import 'td_client.dart';

/// Presence is a protocol command driven by app/account events, not a getter.
/// Per-client ordering prevents a late foreground write from undoing offline.
class TdPresenceReporter with WidgetsBindingObserver {
  TdPresenceReporter(this.reports);
  static final shared = TdPresenceReporter(TdReports.shared);
  final TdReports reports;
  final _tails = <int, Future<void>>{};
  final _submitted = <int, bool>{};
  final _ready = <int>{};
  StreamSubscription<TdScopedUpdate>? _updates;
  StreamSubscription<int>? _accounts;
  bool _foreground = true;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    for (final slot in reports.client.configuredSlots) {
      final id = reports.client.clientId(slot);
      if (id != null && reports.client.isClientReady(id)) _ready.add(id);
    }
    _updates = reports.client
        .subscribeAll(types: const {'updateAuthorizationState'})
        .listen((event) {
          final update = event.update;
          if (update.type != 'updateAuthorizationState') return;
          final id = event.clientId;
          if (update.obj('authorization_state')?.type ==
              'authorizationStateReady') {
            _ready.add(id);
            _submitted.remove(id);
            _sync();
          } else if (update.obj('authorization_state')?.type ==
              'authorizationStateClosed') {
            _ready.remove(id);
            _submitted.remove(id);
          }
        });
    _accounts = reports.client.onActiveClientChanged.listen((_) => _sync());
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      setForeground(state == AppLifecycleState.resumed);

  void setForeground(bool value) {
    _foreground = value;
    _sync();
  }

  void _sync() {
    for (final id in _ready) {
      final online = _foreground && reports.client.requestClientId == id;
      if (_submitted[id] == online) continue;
      _submitted[id] = online;
      _tails[id] = (_tails[id] ?? Future.value()).then((_) async {
        // Drop superseded queued intentions, preserve the most recent one.
        if (_submitted[id] != online || !_ready.contains(id)) return;
        final ok = await reports.send(id, {
          '@type': 'setOption',
          'name': 'online',
          'value': {'@type': 'optionValueBoolean', 'value': online},
        });
        if (!ok && _submitted[id] == online) _submitted.remove(id);
      });
    }
  }

  Future<void> settle() async {
    await Future.wait(_tails.values.toList());
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    await _updates?.cancel();
    await _accounts?.cancel();
    _ready.clear();
    _submitted.clear();
    _started = false;
  }
}
