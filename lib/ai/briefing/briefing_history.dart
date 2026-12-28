//
//  briefing_history.dart
//
//  Unread-aware history lines for chat briefings.
//

import '../telegram/sources.dart';
import '../../summary/summary_history.dart';
import '../../summary/summary_result.dart';

class BriefingHistoryBundle {
  const BriefingHistoryBundle({
    required this.lines,
    required this.lastMessageId,
    required this.totalCount,
    required this.truncated,
  });

  final List<String> lines;
  final int lastMessageId;

  /// In-window (unread / selected period) message count.
  final int totalCount;

  /// True when the window had more messages than the AI line budget.
  final bool truncated;

  bool get isEmpty => lines.isEmpty;
}

/// Briefing history for a selected window.
///
/// [SummaryTimeRange.recent80] walks every unread message (paginated past
/// [lastReadInboxId]); time ranges walk every message in the period. Both stop
/// only at the window boundary or the AI prompt budget, so busy chats no
/// longer silently lose messages beyond a fixed fetch cap.
Future<BriefingHistoryBundle> fetchBriefingHistory({
  int? topic,
  List<Evidence>? evidence,
  String title = "",
  required int chatId,
  required int lastReadInboxId,
  int? throughMessageId,
  void Function()? assertCurrent,
  SummaryTimeRange range = SummaryTimeRange.recent80,
}) async {
  final botCache = <int, bool>{};
  final summary = await fetchHistoryLines(
    topic: topic,
    evidence: evidence,
    incomingOnly: evidence != null && range == SummaryTimeRange.recent80,
    title: title,
    chatId: chatId,
    minUnix: range == SummaryTimeRange.recent80
        ? null
        : summaryMinUnixForRange(range),
    throughMessageId: range == SummaryTimeRange.recent80
        ? throughMessageId
        : null,
    assertCurrent: assertCurrent,
    afterMessageId: range == SummaryTimeRange.recent80 && lastReadInboxId > 0
        ? lastReadInboxId
        : null,
    includeBotReplies: false,
    botCache: botCache,
    // Collect every in-window line — chunked generation below handles the
    // AI prompt budget, so a busy chat's full unread set reaches the model.
    lineCap: null,
  );
  return BriefingHistoryBundle(
    lines: summary.lines,
    lastMessageId: summary.lastMessageId,
    totalCount: summary.lines.length,
    truncated: summary.truncated,
  );
}
