import 'package:flutter/foundation.dart';

import '../tdlib/td_models.dart';

enum TargetHistoryWindowSource { centered, warmRetry, directional, single }

@immutable
class TargetHistoryPage {
  const TargetHistoryPage({
    required this.messages,
    required this.succeeded,
    this.totalCount,
  });

  const TargetHistoryPage.failure()
    : messages = const <ChatMessage>[],
      succeeded = false,
      totalCount = null;

  final List<ChatMessage> messages;
  final bool succeeded;
  final int? totalCount;
}

@immutable
class TargetHistoryWindow {
  const TargetHistoryWindow({
    required this.targetId,
    required this.messages,
    required this.hasOlder,
    required this.hasNewer,
    required this.source,
    required this.authoritativeSingle,
  });

  final int targetId;
  final List<ChatMessage> messages;
  final bool hasOlder;
  final bool hasNewer;
  final TargetHistoryWindowSource source;
  final bool authoritativeSingle;
}

/// Content-free counters included in the process performance snapshot.
abstract final class TargetHistoryWindowDiagnostics {
  static int centeredHits = 0;
  static int warmRetries = 0;
  static int directionalFallbacks = 0;
  static int rejectedSingleWindows = 0;
  static int authoritativeSingleWindows = 0;
  static int timeouts = 0;
  static int staleResults = 0;

  static Map<String, int> get debugSnapshot => <String, int>{
    'centered_hits': centeredHits,
    'warm_retries': warmRetries,
    'directional_fallbacks': directionalFallbacks,
    'single_rejected': rejectedSingleWindows,
    'single_authoritative': authoritativeSingleWindows,
    'timeouts': timeouts,
    'stale_results': staleResults,
  };

  @visibleForTesting
  static void reset() {
    centeredHits = 0;
    warmRetries = 0;
    directionalFallbacks = 0;
    rejectedSingleWindows = 0;
    authoritativeSingleWindows = 0;
    timeouts = 0;
    staleResults = 0;
  }
}

/// Validates and bounds an around-message window. A standalone `getMessage`
/// object is never accepted here: the exact target must also be present in a
/// successful history response.
TargetHistoryWindow? buildTargetHistoryWindow({
  required int targetId,
  required ChatMessage? target,
  required TargetHistoryPage page,
  required TargetHistoryWindowSource source,
  bool olderEdgeConfirmed = false,
  bool newerEdgeConfirmed = false,
  bool directionalProbeCompleted = false,
  int limit = 100,
  int newerQuota = 30,
}) {
  if (!page.succeeded || page.messages.isEmpty || limit <= 0) return null;

  final byId = <int, ChatMessage>{};
  for (final message in page.messages) {
    byId[message.id] = message;
  }
  final targetAlbumId = target?.mediaAlbumId ?? 0;
  final sorted = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  var normalizedTargetId = targetId;
  var exactIndex = sorted.indexWhere((message) => message.id == targetId);
  if (exactIndex < 0 && targetAlbumId != 0) {
    exactIndex = sorted.indexWhere(
      (message) => message.mediaAlbumId == targetAlbumId,
    );
    if (exactIndex >= 0) normalizedTargetId = sorted[exactIndex].id;
  }
  if (exactIndex < 0) return null;

  final exact = sorted[exactIndex];
  final albumId = targetAlbumId != 0 ? targetAlbumId : exact.mediaAlbumId;
  bool belongsToTargetRow(ChatMessage message) => albumId == 0
      ? message.id == normalizedTargetId
      : message.mediaAlbumId == albumId;
  final hasContext = sorted.any((message) => !belongsToTargetRow(message));
  final authoritativeSingle =
      !hasContext &&
      directionalProbeCompleted && olderEdgeConfirmed && newerEdgeConfirmed;
  // A valid one-row history page is renderable. Neither its length nor the
  // approximate total_count proves exhaustion; ordinary edge paging fills it.

  final bounded = _centerTargetWindow(
    sorted,
    targetId: normalizedTargetId,
    limit: limit,
    newerQuota: newerQuota,
  );
  return TargetHistoryWindow(
    targetId: normalizedTargetId,
    messages: List<ChatMessage>.unmodifiable(bounded),
    hasOlder: authoritativeSingle ? false : !olderEdgeConfirmed,
    hasNewer: authoritativeSingle ? false : !newerEdgeConfirmed,
    source: authoritativeSingle ? TargetHistoryWindowSource.single : source,
    authoritativeSingle: authoritativeSingle,
  );
}

List<ChatMessage> _centerTargetWindow(
  List<ChatMessage> sorted, {
  required int targetId,
  required int limit,
  required int newerQuota,
}) {
  if (sorted.length <= limit) return sorted;

  final groups = <List<ChatMessage>>[];
  for (final message in sorted) {
    final albumId = message.mediaAlbumId;
    if (groups.isNotEmpty &&
        albumId != 0 &&
        groups.last.first.mediaAlbumId == albumId) {
      groups.last.add(message);
    } else {
      groups.add(<ChatMessage>[message]);
    }
  }
  final targetGroup = groups.indexWhere(
    (group) => group.any((message) => message.id == targetId),
  );
  if (targetGroup < 0) return const <ChatMessage>[];

  var start = targetGroup;
  var end = targetGroup + 1;
  var count = groups[targetGroup].length;
  var newerCount = 0;
  while (end < groups.length && newerCount < newerQuota) {
    final group = groups[end];
    if (count + group.length > limit) break;
    end++;
    count += group.length;
    newerCount += group.length;
  }
  while (start > 0) {
    final group = groups[start - 1];
    if (count + group.length > limit) break;
    start--;
    count += group.length;
  }
  while (end < groups.length) {
    final group = groups[end];
    if (count + group.length > limit) break;
    end++;
    count += group.length;
  }
  return <ChatMessage>[
    for (var index = start; index < end; index++) ...groups[index],
  ];
}
