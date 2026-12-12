import 'package:flutter/foundation.dart';

/// Fixed-schema counters only. Never pass request parameters or owner IDs.
enum ThermalWorkCounter {
  clockWakeups,
  clockDeliveries,
  clockCallbacks,
  videoScans,
  videoReads,
  videoNewFrames,
  videoDuplicateFrames,
  videoImages,
  videoNotifications,
  videoPrepares,
  videoPrepareFailures,
  videoTailRetries,
  videoTailRecoveries,
  videoPrepareGenericErrors,
  videoPrepareOutOfRange,
  videoPrepareEndOfStream,
  videoPrepareInvalidMetadata,
  videoPrepareOtherErrors,
  videoPrepareTailErrors,
  videoPrepareInteriorErrors,
  videoReadTimeouts,
  videoInvalidFrames,
  videoOperationTimeouts,
  videoImageFailures,
  videoUnavailableFrames,
  videoOtherFailures,
  videoReleases,
  videoStateWrites,
  videoDuplicateStateWritesAvoided,
  tgsPaintNotifications,
  tgsPictureRecords,
  tgsPictureReuses,
  tgsProgressCalls,
  tgsProgressCallsAvoided,
  tgsHistoryModelUpdatesAvoided,
  chatListResorts,
  chatListNotifications,
  chatListBuilds,
  chatRowBuilds,
  tiltEvents,
  tiltNotifications,
  warmupStarts,
  warmupCancelled,
  tdMediaRequests,
  tdHistoryRequests,
  tdMaintenanceRequests,
  tdUserRequests,
}

enum ThermalVisualState {
  visible,
  visibleBehindRoute,
  pageInactive,
  routeOffstage,
  offscreen,
  background,
}

class ThermalWorkMetrics {
  static final shared = ThermalWorkMetrics();
  static const enabled = !kReleaseMode;
  final _totals = List<int>.filled(ThermalWorkCounter.values.length, 0);
  final _previous = List<int>.filled(ThermalWorkCounter.values.length, 0);
  final _owners = <Object, ThermalVisualState>{};
  String _page = 'other';

  void add(ThermalWorkCounter counter, [int amount = 1]) {
    if (enabled) _totals[counter.index] += amount;
  }

  void setPage(String category) {
    if (!enabled) return;
    _page =
        const {
          'chat',
          'profile',
          'settings',
          'media',
          'other',
        }.contains(category)
        ? category
        : 'other';
  }

  void setVisualState(Object owner, ThermalVisualState state) {
    if (enabled) _owners[owner] = state;
  }

  void releaseOwner(Object owner) {
    if (enabled) _owners.remove(owner);
  }

  void recordRequest(Object? type) {
    if (!enabled) return;
    final counter = switch (type) {
      'downloadFile' ||
      'getFile' ||
      'cancelDownloadFile' => ThermalWorkCounter.tdMediaRequests,
      'getChatHistory' ||
      'getMessage' ||
      'getMessages' ||
      'searchChatMessages' ||
      'getChatMessageByDate' => ThermalWorkCounter.tdHistoryRequests,
      'getOption' ||
      'pingProxy' ||
      'getNetworkStatistics' ||
      'viewMessages' ||
      'getChat' => ThermalWorkCounter.tdMaintenanceRequests,
      _ => ThermalWorkCounter.tdUserRequests,
    };
    add(counter);
  }

  Map<String, Object> drain({Map<String, int> gauges = const {}}) {
    final result = <String, Object>{'work_page': _page, ...gauges};
    for (final counter in ThermalWorkCounter.values) {
      result['work_${counter.name}_delta'] =
          _totals[counter.index] - _previous[counter.index];
      _previous[counter.index] = _totals[counter.index];
    }
    for (final state in ThermalVisualState.values) {
      result['work_owners_${state.name}'] = _owners.values
          .where((value) => value == state)
          .length;
    }
    return result;
  }
}
