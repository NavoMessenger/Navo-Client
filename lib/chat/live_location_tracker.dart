import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

/// Watches only the exact message opened by the user. The initial query may
/// finish after a newer update and must never rewind its marker or deadline.
class LiveLocationTracker extends ChangeNotifier {
  LiveLocationTracker(
    this._td,
    this.location, {
    required this.slot,
    required this.chatId,
    required this.messageId,
  }) : _clientId = _td.clientId(slot);

  final TdClient _td;
  final int slot, chatId;
  int messageId;
  final int? _clientId;
  MessageLocation location;
  bool _finished = false;
  bool _disposed = false;
  bool following = true;
  int _revision = 0;
  StreamSubscription<TdScopedUpdate>? _updates;
  Timer? _timer;

  bool get bound =>
      _clientId != null &&
      _td.isClientActiveForSlot(slot, _clientId) &&
      _td.isClientReady(_clientId);
  int get remaining => _finished ? 0 : location.remainingAt(DateTime.now());

  void start() {
    if (!bound || !location.isLive) return;
    _updates = _td
        .subscribeAll(
          types: const {
            'updateMessageContent',
            'updateMessageSendSucceeded',
            'updateMessageSendFailed',
            'updateDeleteMessages',
            'updateAuthorizationState',
          },
        )
        .listen((event) {
          if (event.slot != slot || event.clientId != _clientId) return;
          if (!bound) {
            _finish();
            return;
          }
          final u = event.update;
          if (u.type == 'updateMessageSendSucceeded' ||
              u.type == 'updateMessageSendFailed') {
            final message = u.obj('message');
            if (u.int64('old_message_id') != messageId ||
                message?.int64('chat_id') != chatId)
              return;
            _revision++;
            final id = message?.int64('id');
            if (u.type == 'updateMessageSendFailed' || id == null || id == 0) {
              _finish();
              return;
            }
            messageId = id;
            _apply(message?.obj('content'));
            return;
          }
          if (u.int64('chat_id') != chatId) return;
          if (u.type == 'updateMessageContent' &&
              u.int64('message_id') == messageId) {
            _revision++;
            _apply(u.obj('new_content'));
          } else if (u.type == 'updateDeleteMessages' &&
              u.boolean('is_permanent') == true &&
              (u.int64Array('message_ids') ?? []).contains(messageId)) {
            _finish();
          }
        });
    _schedule();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final revision = _revision;
    try {
      final message = await _td.queryTo(
        {'@type': 'getMessage', 'chat_id': chatId, 'message_id': messageId},
        _clientId!,
        refresh: true,
        timeout: const Duration(seconds: 6),
      );
      if (_disposed ||
          !bound ||
          revision != _revision ||
          message.int64('chat_id') != chatId ||
          message.int64('id') != messageId) {
        return;
      }
      _apply(message.obj('content'));
    } catch (_) {
      // The last received point and local deadline remain usable offline.
    }
  }

  void _apply(TdObject? content) {
    if (_finished || _disposed) return;
    final next = TDParse.locationAttachment(content);
    if (next == null || !next.isLive) {
      if (next != null) location = next;
      _finish();
      return;
    }
    location = next;
    _schedule();
    notifyListeners();
  }

  void _schedule() {
    _timer?.cancel();
    final left = remaining;
    if (left <= 0 || left == MessageLocation.forever) return;
    _timer = Timer(Duration(seconds: (left - 1) % 60 + 1), () {
      if (_disposed) return;
      _schedule();
      notifyListeners();
    });
  }

  void _finish() {
    _finished = true;
    _revision++;
    _timer?.cancel();
    unawaited(_updates?.cancel());
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_updates?.cancel());
    super.dispose();
  }
}
