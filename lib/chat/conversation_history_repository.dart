import 'dart:async';
import 'dart:convert';

import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'chat_target_history_window.dart';
import 'conversation_session_controller.dart';
import 'conversation_history_journal.dart';

enum ConversationHistoryStatus {
  page,
  empty,
  transientFailure,
  unavailable,
  cancelled,
}

enum ConversationHistoryDirection { latest, around, older, newer }

class ConversationHistoryResult {
  const ConversationHistoryResult({
    required this.status,
    required this.request,
    this.response,
    this.error,
  });
  final ConversationHistoryStatus status;
  final Map<String, dynamic> request;
  final Map<String, dynamic>? response;
  final Object? error;
  int get cursor =>
      (request['from_message_id'] as int?) ??
      (request['message_id'] as int?) ??
      0;
  bool get fromLocal =>
      request['only_local'] == true || request['@type'] == 'getMessageLocally';
  ConversationHistoryDirection get direction {
    final offset = (request['offset'] as int?) ?? 0;
    if (cursor == 0) return ConversationHistoryDirection.latest;
    if (offset == -30) return ConversationHistoryDirection.around;
    return offset < 0
        ? ConversationHistoryDirection.newer
        : ConversationHistoryDirection.older;
  }

  bool get succeeded =>
      status == ConversationHistoryStatus.page ||
      status == ConversationHistoryStatus.empty;
}

class ConversationTargetWindowResult {
  const ConversationTargetWindowResult(
    this.status, {
    this.window,
    this.target,
    this.error,
  });
  final ConversationHistoryStatus status;
  final TargetHistoryWindow? window;
  final ChatMessage? target;
  final Object? error;
}

typedef ConversationHistoryQuery =
    Future<Map<String, dynamic>> Function(
      Map<String, dynamic> request,
      int clientId,
      Duration timeout,
    );

/// In-flight identity depends on account/session/query, never a consumer's
/// changing window generation. Consumers independently validate commit tokens.
class ConversationHistoryRepository {
  ConversationHistoryRepository({required this.query});
  static final shared = ConversationHistoryRepository(
    query: (request, clientId, timeout) =>
        TdClient.shared.queryTo(request, clientId, timeout: timeout),
  );
  final ConversationHistoryQuery query;
  final journal = ConversationHistoryJournal();
  final Map<String, Future<ConversationHistoryResult>> _pending = {};

  static Object? _canonical(Object? value) {
    if (value is Map<String, dynamic>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List) return value.map(_canonical).toList();
    return value;
  }

  Future<ConversationHistoryResult> fetch(
    ConversationScope scope,
    Map<String, dynamic> request, {
    bool Function()? isCurrent,
  }) async {
    final frozen = Map<String, dynamic>.unmodifiable(request);
    if (isCurrent != null && !isCurrent()) {
      return ConversationHistoryResult(
        status: ConversationHistoryStatus.cancelled,
        request: frozen,
      );
    }
    final key =
        '${scope.accountId}:${scope.clientId}:${scope.chatId}:${scope.kind.name}:${scope.topicId}:${jsonEncode(_canonical(frozen))}';
    final future = _pending.putIfAbsent(key, () => _perform(scope, frozen));
    final result = await future;
    if (identical(_pending[key], future)) _pending.remove(key);
    if (isCurrent != null && !isCurrent()) {
      return ConversationHistoryResult(
        status: ConversationHistoryStatus.cancelled,
        request: frozen,
      );
    }
    return result;
  }

  Future<ConversationHistoryResult> localThenNetwork(
    ConversationScope scope,
    Map<String, dynamic> localRequest,
    Map<String, dynamic> networkRequest, {
    bool Function()? isCurrent,
    int minimumLocalMessages = 0,
  }) {
    final done = Completer<ConversationHistoryResult>();
    final local = fetch(scope, localRequest, isCurrent: isCurrent);
    var networkStarted = false;
    Timer? sparseGrace;
    bool usable(ConversationHistoryResult result) =>
        result.status == ConversationHistoryStatus.page;
    void complete(ConversationHistoryResult result) {
      if (done.isCompleted) return;
      if (isCurrent != null && !isCurrent()) {
        done.complete(
          ConversationHistoryResult(
            status: ConversationHistoryStatus.cancelled,
            request: result.request,
          ),
        );
      } else {
        done.complete(result);
      }
    }

    void startNetwork() {
      if (networkStarted || done.isCompleted) return;
      if (isCurrent != null && !isCurrent()) {
        complete(
          ConversationHistoryResult(
            status: ConversationHistoryStatus.cancelled,
            request: networkRequest,
          ),
        );
        return;
      }
      networkStarted = true;
      unawaited(
        fetch(scope, networkRequest, isCurrent: isCurrent).then((result) async {
          if (done.isCompleted) return;
          if (!result.succeeded) {
            final lateLocal = await local;
            if (usable(lateLocal)) {
              complete(lateLocal);
              return;
            }
          }
          complete(result);
        }),
      );
    }

    final grace = Timer(const Duration(milliseconds: 250), startNetwork);
    unawaited(
      local.then((result) {
        if (done.isCompleted) return;
        grace.cancel();
        if (!usable(result)) {
          startNetwork();
          return;
        }
        final count = (result.response?['messages'] as List?)?.length ?? 0;
        if (count >= minimumLocalMessages) {
          complete(result);
          return;
        }
        // A tiny cached window otherwise flashes before the rest of history.
        // Give a fast network page one bounded chance to form a stable first
        // frame; offline/slow chats still reveal their local data after 120ms.
        sparseGrace = Timer(
          const Duration(milliseconds: 120),
          () => complete(result),
        );
        startNetwork();
      }),
    );
    return done.future.whenComplete(() {
      grace.cancel();
      sparseGrace?.cancel();
    });
  }

  Future<ConversationHistoryResult> _perform(
    ConversationScope scope,
    Map<String, dynamic> request,
  ) async {
    final requestedAt = journal.revision;
    final local =
        request['only_local'] == true ||
        request['@type'] == 'getMessageLocally';
    // 250ms is a soft consumer deadline, not cancellation of the TDLib query.
    final timeout = local
        ? const Duration(seconds: 2)
        : const Duration(seconds: 12);
    for (var attempt = 0; attempt < (local ? 1 : 2); attempt++) {
      try {
        final raw = await query(
          request,
          scope.clientId,
          timeout,
        ).timeout(timeout);
        final rawMessages = raw['messages'];
        final response = rawMessages is List
            ? <String, dynamic>{
                ...raw,
                'messages': [
                  for (final message
                      in rawMessages.whereType<Map<String, dynamic>>())
                    {...message, '_conversationRevision': requestedAt},
                ],
              }
            : <String, dynamic>{...raw, '_conversationRevision': requestedAt};
        final messages = response['messages'];
        return ConversationHistoryResult(
          status: messages is List && messages.isEmpty
              ? ConversationHistoryStatus.empty
              : ConversationHistoryStatus.page,
          request: request,
          response: response,
        );
      } catch (error) {
        final unavailable =
            error is TdError &&
            (error.code == 401 ||
                error.code == 403 ||
                error.code == 404 ||
                RegExp(
                  'MESSAGE_NOT_FOUND|CHAT_NOT_FOUND|CHAT_ACCESS_DENIED|CHANNEL_PRIVATE',
                ).hasMatch(error.message.toUpperCase()));
        final transient =
            error is TimeoutException ||
            error is TdError &&
                (error.code >= 500 ||
                    error.code == 429 ||
                    RegExp(
                      'NETWORK|CONNECTION|TIMEOUT',
                      caseSensitive: false,
                    ).hasMatch(error.message));
        if (unavailable || !transient || local || attempt == 1) {
          return ConversationHistoryResult(
            status: unavailable
                ? ConversationHistoryStatus.unavailable
                : ConversationHistoryStatus.transientFailure,
            request: request,
            error: error,
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    throw StateError('unreachable history retry');
  }

  /// Owns target-window acquisition. A usable centered history page does not
  /// wait for auxiliary getMessage metadata. No repeated centered query exists.
  Future<ConversationTargetWindowResult> targetWindow(
    ConversationScope scope, {
    required int messageId,
    required Map<String, dynamic> Function(int offset) historyRequest,
    required List<ChatMessage> Function(Map<String, dynamic>) parsePage,
    required bool Function() isCurrent,
    Duration budget = const Duration(seconds: 25),
  }) async {
    final deadline = DateTime.now().add(budget);
    Future<ConversationHistoryResult> bounded(
      Future<ConversationHistoryResult> future,
    ) async {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        return ConversationHistoryResult(
          status: ConversationHistoryStatus.transientFailure,
          request: const {},
          error: TimeoutException('Target window deadline'),
        );
      }
      try {
        return await future.timeout(remaining);
      } on TimeoutException catch (error) {
        return ConversationHistoryResult(
          status: ConversationHistoryStatus.transientFailure,
          request: const {},
          error: error,
        );
      }
    }

    TargetHistoryPage page(ConversationHistoryResult result) =>
        TargetHistoryPage(
          messages: result.succeeded ? parsePage(result.response!) : const [],
          succeeded: result.succeeded,
          totalCount: result.response?['total_count'] as int?,
        );
    ConversationTargetWindowResult cancelled() =>
        const ConversationTargetWindowResult(
          ConversationHistoryStatus.cancelled,
        );
    ConversationTargetWindowResult success(
      TargetHistoryWindow window,
      ChatMessage? target,
    ) => ConversationTargetWindowResult(
      ConversationHistoryStatus.page,
      window: window,
      target: target,
    );
    final metadata = bounded(
      localThenNetwork(
        scope,
        {
          '@type': 'getMessageLocally',
          'chat_id': scope.chatId,
          'message_id': messageId,
        },
        {
          '@type': 'getMessage',
          'chat_id': scope.chatId,
          'message_id': messageId,
        },
        isCurrent: isCurrent,
      ),
    );
    final centered = await bounded(
      fetch(scope, historyRequest(-30), isCurrent: isCurrent),
    );
    if (!isCurrent()) return cancelled();
    var staged = page(centered);
    ChatMessage? target = staged.messages
        .where((m) => m.id == messageId)
        .firstOrNull;
    var window = buildTargetHistoryWindow(
      targetId: messageId,
      target: target,
      page: staged,
      source: TargetHistoryWindowSource.centered,
    );
    if (window != null) {
      TargetHistoryWindowDiagnostics.centeredHits++;
      return success(window, target);
    }
    final verified = await metadata;
    if (!isCurrent()) return cancelled();
    if (verified.succeeded) {
      target ??= parsePage({
        'messages': [verified.response!],
      }).firstOrNull;
    }
    if (verified.status == ConversationHistoryStatus.unavailable) {
      return ConversationTargetWindowResult(
        ConversationHistoryStatus.unavailable,
        error: verified.error,
      );
    }
    if (!centered.succeeded) {
      return ConversationTargetWindowResult(
        centered.status,
        error: centered.error,
      );
    }
    // A photo album sibling can identify the target row without another query.
    window = buildTargetHistoryWindow(
      targetId: messageId,
      target: target,
      page: staged,
      source: TargetHistoryWindowSource.centered,
    );
    if (window != null) return success(window, target);
    if (deadline.isBefore(DateTime.now())) {
      return ConversationTargetWindowResult(
        ConversationHistoryStatus.transientFailure,
        error: TimeoutException('Target window deadline'),
      );
    }
    TargetHistoryWindowDiagnostics.directionalFallbacks++;
    final sides = await Future.wait([
      bounded(fetch(scope, historyRequest(0), isCurrent: isCurrent)),
      bounded(fetch(scope, historyRequest(-99), isCurrent: isCurrent)),
    ]);
    if (!isCurrent()) return cancelled();
    final older = page(sides[0]), newer = page(sides[1]);
    final byId = <int, ChatMessage>{
      for (final item in older.messages) item.id: item,
      for (final item in newer.messages) item.id: item,
      if (older.succeeded && newer.succeeded && target != null)
        target.id: target,
    };
    final sorted = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    final counts = [
      if (older.totalCount != null) older.totalCount!,
      if (newer.totalCount != null) newer.totalCount!,
    ]..sort();
    staged = TargetHistoryPage(
      messages: sorted,
      succeeded: older.succeeded || newer.succeeded,
      totalCount: counts.isEmpty ? null : counts.last,
    );
    window = buildTargetHistoryWindow(
      targetId: messageId,
      target: target,
      page: staged,
      source: TargetHistoryWindowSource.directional,
      olderEdgeConfirmed: older.succeeded && older.messages.isEmpty,
      newerEdgeConfirmed: newer.succeeded && newer.messages.isEmpty,
      directionalProbeCompleted: older.succeeded && newer.succeeded,
    );
    if (window != null) return success(window, target);
    return ConversationTargetWindowResult(
      ConversationHistoryStatus.transientFailure,
      error: sides.where((side) => side.error != null).firstOrNull?.error,
    );
  }

  /// Compatibility with TDLib parsing, not with the old scrolling machinery.
  Future<Map<String, dynamic>> raw(
    ConversationScope scope,
    Map<String, dynamic> request,
  ) async {
    final result = await fetch(scope, request);
    if (result.succeeded) return result.response!;
    throw result.error ?? StateError('History request cancelled');
  }
}
