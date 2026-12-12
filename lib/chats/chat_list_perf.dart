//
//  chat_list_perf.dart
//
//  Debug startup counters plus fixed-category Profile thermal build counters.
//  Release builds disable both sets of counters.
//

import 'package:flutter/foundation.dart';

import '../app/thermal_work_metrics.dart';

/// Debug counters: model notify count, list build count, row build count.
class ChatListPerf {
  /// Event names only: never retain text, account identifiers or payloads.
  static final Map<String, int> inputEvents = {};
  static void recordInputEvent(String event) {
    if (!kDebugMode) return;
    inputEvents.update(event, (count) => count + 1, ifAbsent: () => 1);
  }

  static int notifyCount = 0;
  static int listBuilds = 0;
  static int rowBuilds = 0;
  static int rowFingerprintComputations = 0;
  static int interactiveLoads = 0;
  static int backgroundBatches = 0;
  static int backgroundYields = 0;
  static Duration backgroundWork = Duration.zero;
  static final Map<String, int> loadChatsCalls = {};
  static final Map<String, int> retryCounts = {};
  static final Map<String, DateTime> exhaustedAt = {};
  static final Map<String, int> exhaustedChatCounts = {};
  static DateTime? _lastLogAt;

  static void reset() {
    if (!kDebugMode) return;
    inputEvents.clear();
    notifyCount = 0;
    listBuilds = 0;
    rowBuilds = 0;
    rowFingerprintComputations = 0;
    interactiveLoads = 0;
    backgroundBatches = 0;
    backgroundYields = 0;
    backgroundWork = Duration.zero;
    loadChatsCalls.clear();
    retryCounts.clear();
    exhaustedAt.clear();
    exhaustedChatCounts.clear();
    _lastLogAt = null;
  }

  static void recordNotify() {
    if (!kDebugMode) return;
    notifyCount++;
    maybeLog();
  }

  static void recordListBuild() {
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.chatListBuilds);
    if (!kDebugMode) return;
    listBuilds++;
  }

  static void recordRowBuild() {
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.chatRowBuilds);
    if (!kDebugMode) return;
    rowBuilds++;
  }

  static void recordRowFingerprint() {
    if (!kDebugMode) return;
    rowFingerprintComputations++;
  }

  static void recordInteractiveLoad() {
    if (!kDebugMode) return;
    interactiveLoads++;
  }

  static void recordBackgroundBatch(Duration elapsed) {
    if (!kDebugMode) return;
    backgroundBatches++;
    backgroundWork += elapsed;
  }

  static void recordBackgroundYield() {
    if (!kDebugMode) return;
    backgroundYields++;
  }

  static void recordLoadChats(String key) {
    if (!kDebugMode) return;
    loadChatsCalls[key] = (loadChatsCalls[key] ?? 0) + 1;
  }

  static void recordLoadRetry(String key) {
    if (!kDebugMode) return;
    retryCounts[key] = (retryCounts[key] ?? 0) + 1;
  }

  static void recordListExhausted(String key, int chatCount) {
    if (!kDebugMode) return;
    exhaustedAt[key] = DateTime.now();
    exhaustedChatCounts[key] = chatCount;
  }

  /// Throttled summary — prints at most once per 250ms so the startup burst
  /// collapses into a few readable lines instead of spamming the console.
  static void maybeLog() {
    if (!kDebugMode) return;
    final now = DateTime.now();
    final last = _lastLogAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastLogAt = now;
    // debugPrint(
    //   '[chatlist] notify=$notifyCount listBuild=$listBuilds rowBuild=$rowBuilds',
    // );
  }
}
