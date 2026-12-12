import 'dart:async';

import 'package:flutter/widgets.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

abstract class AnimatedEmojiInteractionRuntime {
  int get slot;
  int get clientId;
  Stream<TdScopedUpdate> get updates;
  Stream<int> get accountChanges;
  bool owns(int slot, int clientId);
  Future<Map<String, dynamic>> query(Map<String, dynamic> body, int clientId);
}

class TdAnimatedEmojiInteractionRuntime
    implements AnimatedEmojiInteractionRuntime {
  @override
  int get slot => TdClient.shared.activeSlot;
  @override
  int get clientId => TdClient.shared.clientId(slot) ?? 0;
  @override
  Stream<TdScopedUpdate> get updates => TdClient.shared.subscribeAll();
  @override
  Stream<int> get accountChanges => TdClient.shared.onActiveClientChanged;
  @override
  bool owns(int slot, int clientId) =>
      TdClient.shared.isClientActiveForSlot(slot, clientId);
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> body, int clientId) =>
      TdClient.shared.queryTo(
        body,
        clientId,
        timeout: const Duration(seconds: 8),
      );
}

/// One transient effect across the app, with no decoder or request backlog.
class AnimatedEmojiEffectBudget {
  static final shared = AnimatedEmojiEffectBudget();
  AnimatedEmojiInteractionController? _owner;

  void acquire(AnimatedEmojiInteractionController owner) {
    if (identical(_owner, owner)) return;
    _owner?.finishEffect();
    _owner = owner;
  }

  void release(AnimatedEmojiInteractionController owner) {
    if (identical(_owner, owner)) _owner = null;
  }
}

class AnimatedEmojiInteractionController extends ChangeNotifier
    with WidgetsBindingObserver {
  AnimatedEmojiInteractionController({
    required this.runtime,
    required this.chatId,
    required this.messageId,
    required this.emoji,
    AnimatedEmojiEffectBudget? budget,
    DateTime Function()? now,
  }) : slot = runtime.slot,
       clientId = runtime.clientId,
       _budget = budget ?? AnimatedEmojiEffectBudget.shared,
       _now = now ?? DateTime.now {
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _updates = runtime.updates.listen(_onUpdate);
    _accounts = runtime.accountChanges.listen((_) => _invalidate());
  }

  // Keep explicit clicks distinct from ordinary small visibility cycle IDs.
  static int _nextCycle = 1 << 30;
  final AnimatedEmojiInteractionRuntime runtime;
  final int chatId, messageId, slot, clientId;
  final String emoji;
  final AnimatedEmojiEffectBudget _budget;
  final DateTime Function() _now;
  late final StreamSubscription<TdScopedUpdate> _updates;
  late final StreamSubscription<int> _accounts;
  bool _active = false,
      _foreground = false,
      _pending = false,
      _disposed = false;
  bool _remoteEffect = false, _watchingSent = false;
  int _generation = 0;
  int replayCycle = 0;
  int effectCycle = 0;
  Map<String, dynamic>? effect;
  DateTime? _lastClick;
  Timer? _deadline;

  bool get canPlay =>
      !_disposed && _active && _foreground && runtime.owns(slot, clientId);

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    if (!active) _invalidate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _invalidate();
  }

  Future<void> click() async {
    if (!canPlay || _pending || effect != null || messageId <= 0) return;
    final time = _now();
    if (_lastClick != null &&
        time.difference(_lastClick!) < const Duration(milliseconds: 300)) {
      return;
    }
    _lastClick = time;
    replayCycle = _nextCycle++;
    notifyListeners();
    _pending = true;
    final generation = _generation;
    try {
      final sticker = await runtime.query({
        '@type': 'clickAnimatedEmojiMessage',
        'chat_id': chatId,
        'message_id': messageId,
      }, clientId);
      if (generation != _generation || !canPlay) return;
      if (sticker.type == 'sticker' && effect == null) {
        _show(sticker, remote: false);
      }
    } catch (_) {
      // TDLib 404 explicitly asks for the ordinary animation, replayed above.
      // Failed interaction requests also leave that local feedback intact.
    } finally {
      if (generation == _generation) _pending = false;
    }
  }

  void _onUpdate(TdScopedUpdate event) {
    final update = event.update;
    if (!canPlay ||
        event.slot != slot ||
        event.clientId != clientId ||
        update.type != 'updateAnimatedEmojiMessageClicked' ||
        update.int64('chat_id') != chatId ||
        update.int64('message_id') != messageId) {
      return;
    }
    final sticker = update.obj('sticker');
    if (sticker != null && effect == null) _show(sticker, remote: true);
  }

  void _show(Map<String, dynamic> sticker, {required bool remote}) {
    final format = sticker.obj('format')?.type;
    if (!canPlay ||
        (sticker.obj('sticker')?.int64('id') ?? 0) <= 0 ||
        (format != 'stickerFormatTgs' && format != 'stickerFormatWebm')) {
      return;
    }
    _budget.acquire(this);
    effect = sticker;
    effectCycle = _nextCycle++;
    _remoteEffect = remote;
    _watchingSent = false;
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 12), finishEffect);
    notifyListeners();
  }

  /// Called only after the effect's first frame is ready to be displayed.
  void effectReady() {
    if (!canPlay || effect == null || _watchingSent) return;
    _watchingSent = true;
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 8), finishEffect);
    if (_remoteEffect && emoji.isNotEmpty) {
      unawaited(
        runtime
            .query({
              '@type': 'sendChatAction',
              'chat_id': chatId,
              'action': {
                '@type': 'chatActionWatchingAnimations',
                'emoji': emoji,
              },
            }, clientId)
            .catchError((Object _) => <String, dynamic>{}),
      );
    }
  }

  void finishEffect() {
    _deadline?.cancel();
    _deadline = null;
    _budget.release(this);
    if (effect == null) return;
    effect = null;
    if (!_disposed) notifyListeners();
  }

  void _invalidate() {
    _generation++;
    _pending = false;
    finishEffect();
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidate();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_updates.cancel());
    unawaited(_accounts.cancel());
    super.dispose();
  }
}
