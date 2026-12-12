import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'td_client.dart';
import 'json_helpers.dart';

/// User observations are commands: never cache their success or latch failure.
/// Only identical commands currently in flight are shared.
class TdReports {
  TdReports(this.client);
  static final shared = TdReports(TdClient.shared);
  final TdClient client;
  final _pending = <(int, String), Future<bool>>{};

  final _viewPending = <(int, int, String, bool, int), Future<bool>>{};

  Future<bool> send(int clientId, Map<String, dynamic> request) {
    if (request.type != 'viewMessages') return _send(clientId, request);
    final chatId = request.int64('chat_id');
    final ids =
        (request['message_ids'] as List? ?? const [])
            .whereType<int>()
            .where((id) => id > 0)
            .toSet()
            .toList()
          ..sort();
    if (chatId == null || ids.isEmpty) return Future.value(false);
    final source = jsonEncode(request['source']);
    final force = request['force_read'] == true;
    final keys = [for (final id in ids) (clientId, chatId, source, force, id)];
    final existing = <Future<bool>>{
      for (final key in keys)
        if (_viewPending[key] case final pending?) pending,
    };
    final missing = keys
        .where((key) => !_viewPending.containsKey(key))
        .toList();
    if (missing.isNotEmpty) {
      late final Future<bool> sent;
      sent =
          _send(clientId, {
            ...request,
            'message_ids': [for (final key in missing) key.$5],
          }).whenComplete(() {
            for (final key in missing) {
              if (identical(_viewPending[key], sent)) _viewPending.remove(key);
            }
          });
      for (final key in missing) {
        _viewPending[key] = sent;
      }
      existing.add(sent);
    }
    return Future.wait(existing).then((values) => values.every((ok) => ok));
  }

  Future<bool> _send(int clientId, Map<String, dynamic> request) {
    if (clientId == 0) return Future.value(false);
    final key = (clientId, jsonEncode(request));
    final pending = _pending[key];
    if (pending != null) return pending;
    late final Future<bool> result;
    result = client
        .queryTo(request, clientId, timeout: const Duration(seconds: 10))
        .then(
          (_) => true,
          onError: (Object error, StackTrace stack) {
            // Do not log message text, account identities or payloads.
            debugPrint(
              'TDLib report ${request['@type']} failed (${error.runtimeType})',
            );
            return false;
          },
        )
        .whenComplete(() {
          if (identical(_pending[key], result)) _pending.remove(key);
        });
    _pending[key] = result;
    return result;
  }
}

/// Captures ownership before media loading; an old viewer cannot report using
/// the newly selected account. Cleanup can still close the original session.
class TdMediaReports {
  TdMediaReports({TdReports? reports, int? accountSlot})
    : reports = reports ?? TdReports.shared,
      slot = accountSlot ?? (reports ?? TdReports.shared).client.activeSlot {
    clientId = this.reports.client.clientId(slot) ?? 0;
  }
  final TdReports reports;
  final int slot;
  late final int clientId;
  bool get ownsClient =>
      reports.client.clientId(slot) == clientId && clientId != 0;
  bool get isCurrent => ownsClient && reports.client.activeSlot == slot;

  Future<bool> opened(int chatId, int messageId) {
    if (!isCurrent || chatId == 0 || messageId <= 0) return Future.value(false);
    return reports.send(clientId, {
      '@type': 'openMessageContent',
      'chat_id': chatId,
      'message_id': messageId,
    });
  }
}

/// Serializes open/close pairs, including close during an in-flight open.
class TdStoryExposure {
  TdStoryExposure(this.owner);
  final TdMediaReports owner;
  (int, int)? _desired;
  (int, int)? _opened;
  Future<void> _tail = Future.value();
  bool _closed = false;

  Future<void> show(int chatId, int storyId) {
    if (_closed) return Future.value();
    _desired = (chatId, storyId);
    return _enqueue();
  }

  Future<void> close() {
    _closed = true;
    _desired = null;
    return _enqueue();
  }

  Future<void> hide() {
    _desired = null;
    return _enqueue();
  }

  Future<void> _enqueue() {
    _tail = _tail.then((_) async {
      final desired = owner.isCurrent ? _desired : null;
      if (_opened == desired) return;
      final previous = _opened;
      _opened = null;
      if (previous != null && owner.ownsClient) {
        await owner.reports.send(owner.clientId, {
          '@type': 'closeStory',
          'story_poster_chat_id': previous.$1,
          'story_id': previous.$2,
        });
      }
      if (desired == null || !owner.isCurrent || desired != _desired) return;
      _opened = desired;
      await owner.reports.send(owner.clientId, {
        '@type': 'openStory',
        'story_poster_chat_id': desired.$1,
        'story_id': desired.$2,
      });
    });
    return _tail;
  }
}
