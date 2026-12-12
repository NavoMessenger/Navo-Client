import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

enum InlineEmojiSourceFormat { tgs, webm }

@immutable
class InlineEmojiSourceKey {
  const InlineEmojiSourceKey({
    required this.accountSlot,
    required this.fileId,
    required this.format,
    required this.physicalSizeBucket,
    this.loop = false,
  });

  final int accountSlot;
  final int fileId;
  final InlineEmojiSourceFormat format;
  final int physicalSizeBucket;
  final bool loop;

  @override
  bool operator ==(Object other) =>
      other is InlineEmojiSourceKey &&
      other.accountSlot == accountSlot &&
      other.fileId == fileId &&
      other.format == format &&
      other.physicalSizeBucket == physicalSizeBucket &&
      other.loop == loop;

  @override
  int get hashCode =>
      Object.hash(accountSlot, fileId, format, physicalSizeBucket, loop);
}

@immutable
class InlineEmojiOccurrenceCandidate {
  const InlineEmojiOccurrenceCandidate({
    required this.source,
    required this.distanceToCenter,
    this.occurrenceIndex,
  });

  final InlineEmojiSourceKey source;
  final double distanceToCenter;

  /// Stable index in the owning paragraph. Visible-only candidate lists must
  /// not renumber occurrences or grants would animate the wrong placeholder.
  final int? occurrenceIndex;
}

class InlineEmojiPlaybackBudget extends ChangeNotifier {
  InlineEmojiPlaybackBudget._();

  static final shared = InlineEmojiPlaybackBudget._();

  bool _compact = false;
  bool get compact => _compact;
  // Visible placements are all eligible for playback. These are only hard
  // safety ceilings for pathological text/route construction; normal visible
  // content never becomes a static first frame because of a per-chat quota.
  int get totalSourceLimit => _compact ? 256 : 512;
  int get regionSourceLimit => _compact ? 128 : 256;
  int get totalPlacementLimit => _compact ? 512 : 1024;
  int get regionPlacementLimit => _compact ? 256 : 512;
  int get preferredFramesPerSecond => _compact ? 15 : 30;
  int get totalLimit => totalSourceLimit;
  int get regionLimit => regionSourceLimit;

  void setCompact(bool value) {
    if (_compact == value) return;
    _compact = value;
    notifyListeners();
  }
}

@immutable
class InlineEmojiPlaybackGrant {
  const InlineEmojiPlaybackGrant({
    this.sources = const <InlineEmojiSourceKey>{},
    this.occurrenceIndexes = const <int>{},
  });

  final Set<InlineEmojiSourceKey> sources;
  final Set<int> occurrenceIndexes;
  int get sourceCount => sources.length;
  int get placementCount => occurrenceIndexes.length;
  bool allowsSource(InlineEmojiSourceKey source) => sources.contains(source);
  bool allowsOccurrence(int index) => occurrenceIndexes.contains(index);

  @override
  bool operator ==(Object other) =>
      other is InlineEmojiPlaybackGrant &&
      setEquals(other.sources, sources) &&
      setEquals(other.occurrenceIndexes, occurrenceIndexes);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(sources),
    Object.hashAllUnordered(occurrenceIndexes),
  );
}

@immutable
class _InlineEmojiRegionCandidate {
  const _InlineEmojiRegionCandidate({
    required this.occurrences,
    required this.distanceToCenter,
  });

  final List<InlineEmojiOccurrenceCandidate> occurrences;
  final double distanceToCenter;
}

/// Per-chat arbitration based on unique decoded sources plus cheap placements.
class InlineEmojiPlaybackCoordinator extends ChangeNotifier {
  InlineEmojiPlaybackCoordinator({InlineEmojiPlaybackBudget? budget})
    : _budget = budget ?? InlineEmojiPlaybackBudget.shared {
    _instances.add(this);
    _budget.addListener(_scheduleRecompute);
  }

  static const double _replacementHysteresis = 48;
  static final Set<InlineEmojiPlaybackCoordinator> _instances = {};

  static int get totalAdmittedSources =>
      _instances.fold(0, (sum, item) => sum + item.admittedSourceCount);
  static int get totalAdmittedPlacements =>
      _instances.fold(0, (sum, item) => sum + item.admittedPlacementCount);
  static int get totalStaticFallbacks =>
      _instances.fold(0, (sum, item) => sum + item.staticFallbackCount);
  static int get totalCandidates =>
      _instances.fold(0, (sum, item) => sum + item.candidateOccurrenceCount);
  static int get totalAdmitted => totalAdmittedPlacements;

  final InlineEmojiPlaybackBudget _budget;
  final Map<Object, _InlineEmojiRegionCandidate> _candidates = {};
  Map<Object, InlineEmojiPlaybackGrant> _grants = const {};
  bool _scheduled = false;
  bool _disposed = false;
  bool _suspended = false;
  int _admittedSources = 0;
  int _admittedPlacements = 0;
  int _staticFallbacks = 0;

  InlineEmojiPlaybackGrant grantForRegion(Object id) =>
      _grants[id] ?? const InlineEmojiPlaybackGrant();
  int grantFor(Object id) => grantForRegion(id).placementCount;
  int get admittedSourceCount => _admittedSources;
  int get admittedPlacementCount => _admittedPlacements;
  int get admittedCount => _admittedPlacements;
  int get staticFallbackCount => _staticFallbacks;
  int get candidateCount => _candidates.length;
  bool get suspended => _suspended;
  int get candidateOccurrenceCount => _candidates.values.fold(
    0,
    (sum, region) => sum + region.occurrences.length,
  );

  /// Retains visible candidates but revokes every playback grant while the
  /// transcript is moving. Static emoji thumbnails remain available.
  void setSuspended(bool value) {
    if (_disposed || _suspended == value) return;
    _suspended = value;
    if (value) {
      if (_grants.isNotEmpty) {
        _replaceGrants(const {});
        notifyListeners();
      }
      return;
    }
    _scheduleRecompute();
  }

  void updateRegion(
    Object id, {
    required List<InlineEmojiOccurrenceCandidate> occurrences,
    required bool visible,
    required double distanceToCenter,
  }) {
    if (!visible || occurrences.isEmpty) {
      remove(id);
      return;
    }
    _candidates[id] = _InlineEmojiRegionCandidate(
      occurrences: List.unmodifiable(occurrences),
      distanceToCenter: distanceToCenter,
    );
    _scheduleRecompute();
  }

  /// Compatibility helper for surfaces that only know an occurrence count.
  /// Each occurrence is conservatively treated as a distinct source.
  void update(
    Object id, {
    required int count,
    required bool visible,
    required double distanceToCenter,
  }) {
    updateRegion(
      id,
      visible: visible,
      distanceToCenter: distanceToCenter,
      occurrences: [
        for (var index = 0; index < count; index++)
          InlineEmojiOccurrenceCandidate(
            source: InlineEmojiSourceKey(
              accountSlot: 0,
              fileId: Object.hash(id, index),
              format: InlineEmojiSourceFormat.tgs,
              physicalSizeBucket: 32,
            ),
            distanceToCenter: distanceToCenter,
          ),
      ],
    );
  }

  void remove(Object id) {
    final changed = _candidates.remove(id) != null || _grants.containsKey(id);
    if (changed) _scheduleRecompute();
  }

  void clear() {
    _candidates.clear();
    if (_grants.isEmpty) return;
    _replaceGrants(const {});
    notifyListeners();
  }

  void recomputeNowForTest() => _recompute();

  void _scheduleRecompute() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!_disposed) _recompute();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _recompute() {
    if (_disposed) return;
    if (_suspended) {
      if (_grants.isNotEmpty) {
        _replaceGrants(const {});
        notifyListeners();
      }
      return;
    }
    final pairs =
        <({Object region, InlineEmojiSourceKey source, double score})>[];
    for (final entry in _candidates.entries) {
      final nearest = <InlineEmojiSourceKey, double>{};
      for (final occurrence in entry.value.occurrences) {
        final previous = nearest[occurrence.source];
        if (previous == null || occurrence.distanceToCenter < previous) {
          nearest[occurrence.source] = occurrence.distanceToCenter;
        }
      }
      for (final source in nearest.entries) {
        final incumbent =
            _grants[entry.key]?.sources.contains(source.key) == true;
        pairs.add((
          region: entry.key,
          source: source.key,
          score: source.value - (incumbent ? _replacementHysteresis : 0),
        ));
      }
    }
    pairs.sort((a, b) => a.score.compareTo(b.score));

    final globallyGranted = <InlineEmojiSourceKey>{};
    final regionSources = <Object, Set<InlineEmojiSourceKey>>{};
    for (final pair in pairs) {
      final sources = regionSources.putIfAbsent(pair.region, () => {});
      if (sources.length >= _budget.regionSourceLimit) continue;
      if (!globallyGranted.contains(pair.source) &&
          globallyGranted.length >= _budget.totalSourceLimit) {
        continue;
      }
      sources.add(pair.source);
      globallyGranted.add(pair.source);
    }

    final regions = _candidates.entries.toList()
      ..sort(
        (a, b) => a.value.distanceToCenter.compareTo(b.value.distanceToCenter),
      );
    var remainingPlacements = _budget.totalPlacementLimit;
    final next = <Object, InlineEmojiPlaybackGrant>{};
    for (final region in regions) {
      if (remainingPlacements <= 0) break;
      final sources = regionSources[region.key] ?? const {};
      if (sources.isEmpty) continue;
      final ordered = region.value.occurrences.indexed.toList()
        ..sort(
          (a, b) => a.$2.distanceToCenter.compareTo(b.$2.distanceToCenter),
        );
      final indexes = <int>{};
      for (final occurrence in ordered) {
        if (indexes.length >= _budget.regionPlacementLimit ||
            indexes.length >= remainingPlacements) {
          break;
        }
        if (sources.contains(occurrence.$2.source)) {
          indexes.add(occurrence.$2.occurrenceIndex ?? occurrence.$1);
        }
      }
      if (indexes.isEmpty) continue;
      next[region.key] = InlineEmojiPlaybackGrant(
        sources: Set.unmodifiable(sources),
        occurrenceIndexes: Set.unmodifiable(indexes),
      );
      remainingPlacements -= indexes.length;
    }
    if (mapEquals(next, _grants)) return;
    _replaceGrants(next);
    notifyListeners();
  }

  void _replaceGrants(Map<Object, InlineEmojiPlaybackGrant> next) {
    _grants = Map.unmodifiable(next);
    final sources = <InlineEmojiSourceKey>{};
    var placements = 0;
    for (final grant in next.values) {
      sources.addAll(grant.sources);
      placements += grant.placementCount;
    }
    _admittedSources = sources.length;
    _admittedPlacements = placements;
    _staticFallbacks = (candidateOccurrenceCount - placements).clamp(
      0,
      1 << 30,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _instances.remove(this);
    _budget.removeListener(_scheduleRecompute);
    _candidates.clear();
    _grants = const {};
    super.dispose();
  }
}

class InlineEmojiPlaybackScope extends InheritedWidget {
  const InlineEmojiPlaybackScope({
    super.key,
    required this.coordinator,
    required super.child,
  });

  final InlineEmojiPlaybackCoordinator coordinator;

  static InlineEmojiPlaybackCoordinator? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<InlineEmojiPlaybackScope>()
          ?.coordinator;

  @override
  bool updateShouldNotify(InlineEmojiPlaybackScope oldWidget) =>
      coordinator != oldWidget.coordinator;
}
