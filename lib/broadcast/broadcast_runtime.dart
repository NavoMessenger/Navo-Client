import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';
import '../tdlib/td_client.dart';
import 'broadcast_controller.dart';
import 'broadcast_gateway.dart';
import 'broadcast_models.dart';
import 'broadcast_store.dart';

/// Initialized only by the main entrypoint, after the auxiliary-window return.
class BroadcastRuntime with WidgetsBindingObserver {
  BroadcastRuntime._();
  static final shared = BroadcastRuntime._();
  Future<void>? _initializing;
  BroadcastController? controller;
  final gateway = TdBroadcastGateway();
  final _identities = <int, (int, int)>{};
  bool _foreground = true;
  bool _mainOwner = false;
  final _removedSlots = <int>{};
  void startMainOwner() {
    _mainOwner = true;
    unawaited(
      initialize().catchError((Object e, StackTrace s) {
        // Feature storage failure must not prevent the Telegram client starting.
        debugPrint('Broadcast storage unavailable: ${e.runtimeType}');
      }),
    );
  }

  Future<void> initialize() {
    if (!_mainOwner) return Future.error(BroadcastError('mainWindowOnly'));
    return _initializing ??= _open().catchError((Object e, StackTrace s) {
      _initializing = null;
      Error.throwWithStackTrace(e, s);
    });
  }

  Future<void> _open() async {
    final support = await getApplicationSupportDirectory();
    final root = Directory('${support.path}/broadcast');
    root.createSync(recursive: true);
    final store = BroadcastStore(
      sqlite3.open('${root.path}/broadcast.sqlite'),
      Directory('${root.path}/attachments'),
    );
    for (final slot in _removedSlots) {
      store.clearSlot(slot);
    }
    store.recover();
    gateway.onIdentity = (slot, client, user) {
      _identities[slot] = (client, user);
    };
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    controller = BroadcastController(
      store: store,
      gateway: gateway,
      canEdit: (slot) {
        final client = TdClient.shared.clientId(slot);
        return !_removedSlots.contains(slot) &&
            client != null &&
            TdClient.shared.isClientActiveForSlot(slot, client);
      },
      canExecute: (slot) {
        final client = TdClient.shared.clientId(slot);
        final identity = _identities[slot];
        final wrongOwner = store.allTasks().any(
          (t) =>
              t.slot == slot &&
              t.state == BroadcastTaskState.running &&
              t.userId != identity?.$2,
        );
        return !_removedSlots.contains(slot) &&
            !wrongOwner &&
            identity?.$1 == client &&
            _foreground &&
            client != null &&
            TdClient.shared.isClientReady(client) &&
            TdClient.shared.latestConnectionStateType(client) ==
                'connectionStateReady' &&
            TdClient.shared.isClientActiveForSlot(slot, client);
      },
    );
    WidgetsBinding.instance.addObserver(this);
    TdClient.shared.onActiveClientChanged.listen((_) {
      controller?.pauseAll('accountChanged');
    });
    TdClient.shared.subscribeAll().listen((event) {
      if (TdClient.shared.clientId(event.slot) != event.clientId) return;
      if (event.update['@type'] == 'updateAuthorizationState' ||
          event.update['@type'] == 'updateConnectionState') {
        final state = TdBroadcastGateway.object(
          event.update['authorization_state'] ?? event.update['state'],
        )['@type'];
        if (state != 'authorizationStateReady' &&
            state != 'connectionStateReady') {
          controller?.pauseSlot(event.slot, 'accountUnavailable');
        }
      }
      final type = event.update['@type'];
      if (type != 'updateMessageSendSucceeded' &&
          type != 'updateMessageSendFailed') {
        return;
      }
      final identity = _identities[event.slot];
      if (identity == null || identity.$1 != event.clientId) return;
      // An account slot cannot inherit a different Telegram identity's records.
      if (store.allTasks().any(
        (t) => t.slot == event.slot && t.userId != identity.$2,
      )) {
        return;
      }
      controller?.onUpdate(event.slot, event.update);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) controller?.pauseAll('background');
  }

  void beginShutdown() {
    _foreground = false;
    _mainOwner = false;
    controller?.pauseAll('shutdown');
  }

  void clearSlot(int slot) {
    _removedSlots.add(slot);
    _identities.remove(slot);
    controller?.clearSlot(slot);
  }
}
