import 'dart:async';
import 'dart:collection';
import '../tdlib/td_models.dart';

enum ServiceTargetStatus { ready, missing, failed }

class ServiceTargetResult {
  const ServiceTargetResult(this.status, [this.message]);
  final ServiceTargetStatus status;
  final ChatMessage? message;
}

typedef ServiceQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>, Duration);

/// Owned by one account session, bounded queue shared by all mounted event rows.
class ServiceMessageRepository {
  ServiceMessageRepository({required this.query, required this.lookup});
  final ServiceQuery query;
  final ChatMessage? Function(int chatId, int id) lookup;
  final _pending = <(int, int), Future<ServiceTargetResult>>{};
  final _interests = <(int, int), List<bool Function()>>{};
  final _cache = LinkedHashMap<(int, int), ServiceTargetResult>();
  final _queue = Queue<void Function()>();
  var _active = 0;
  bool _disposed = false;
  int get activeCount => _active;
  int get queuedCount => _queue.length;

  Future<ServiceTargetResult> target(
    int chatId,
    int id, {
    bool retry = false,
    bool Function()? isRelevant,
  }) {
    if (_disposed)
      return Future.value(
        const ServiceTargetResult(ServiceTargetStatus.failed),
      );
    final local = lookup(chatId, id);
    if (local != null)
      return Future.value(
        ServiceTargetResult(ServiceTargetStatus.ready, local),
      );
    final key = (chatId, id);
    if (retry) _cache.remove(key);
    final cached = _cache[key];
    if (cached != null) return Future.value(cached);
    (_interests[key] ??= []).add(isRelevant ?? () => true);
    return _pending.putIfAbsent(key, () {
      final done = Completer<ServiceTargetResult>();
      _queue.add(() async {
        ServiceTargetResult result;
        try {
          result =
              _disposed || !(_interests[key]?.any((test) => test()) ?? false)
              ? const ServiceTargetResult(ServiceTargetStatus.failed)
              : await _load(chatId, id);
        } catch (_) {
          result = const ServiceTargetResult(ServiceTargetStatus.failed);
        }
        if (!_disposed && result.status != ServiceTargetStatus.failed) {
          _cache[key] = result;
          while (_cache.length > 256) {
            _cache.remove(_cache.keys.first);
          }
        }
        _pending.remove(key);
        _interests.remove(key);
        done.complete(result);
        _active--;
        _drain();
      });
      scheduleMicrotask(_drain);
      return done.future;
    });
  }

  void _drain() {
    while (_active < 6 && _queue.isNotEmpty) {
      _active++;
      _queue.removeFirst()();
    }
  }

  Future<ServiceTargetResult> _load(int chat, int id) async {
    try {
      final local = await query({
        '@type': 'getMessageLocally',
        'chat_id': chat,
        'message_id': id,
      }, const Duration(seconds: 2)).timeout(const Duration(seconds: 2));
      final parsed = local['@type'] == 'message'
          ? TDParse.message(local)
          : null;
      if (parsed != null && parsed.id == id && parsed.chatId == chat)
        return ServiceTargetResult(ServiceTargetStatus.ready, parsed);
    } catch (_) {}
    for (var attempt = 0; attempt < 2; attempt++) {
      if (_disposed)
        return const ServiceTargetResult(ServiceTargetStatus.failed);
      try {
        final raw = await query({
          '@type': 'getMessage',
          'chat_id': chat,
          'message_id': id,
        }, const Duration(seconds: 12)).timeout(const Duration(seconds: 12));
        if (raw['@type'] == 'error') {
          if (_permanent(raw.toString()))
            return const ServiceTargetResult(ServiceTargetStatus.missing);
          throw StateError('service target unavailable');
        }
        final message = raw['@type'] == 'message' ? TDParse.message(raw) : null;
        if (message != null && message.id == id && message.chatId == chat)
          return ServiceTargetResult(ServiceTargetStatus.ready, message);
      } catch (e) {
        if (_permanent(e.toString()))
          return const ServiceTargetResult(ServiceTargetStatus.missing);
      }
      if (attempt == 0)
        await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return const ServiceTargetResult(ServiceTargetStatus.failed);
  }

  bool _permanent(String error) => RegExp(
    r'\b(403|404)\b|MESSAGE_NOT_FOUND|CHAT_ACCESS_DENIED|CHANNEL_PRIVATE|MESSAGE_ID_INVALID',
  ).hasMatch(error);
  void invalidate(int chat, int id) {
    _cache.remove((chat, id));
  }

  void dispose() {
    _disposed = true;
    _cache.clear();
    _drain();
  }
}
