import 'dart:async';

enum AdOutcome { notShown, failed, dismissed, unknown }

enum AdSource { admob, owner }

enum AdPlacementKind {
  preRoll,
  postRoll,
  album,
  botBanner,
  ownerBanner,
  ownerFeed,
  ownerInterstitial,
}

class AdPlacement {
  const AdPlacement(this.sessionId, this.kind);
  final Object sessionId;
  final AdPlacementKind kind;
}

class AdDismissal {
  const AdDismissal(
    this.displayId,
    this.placement, {
    this.source = AdSource.admob,
  });
  final Object displayId;
  final AdPlacement placement;
  final AdSource source;
}

class AdResult {
  const AdResult(this.outcome, this.settled);
  factory AdResult.skipped() =>
      AdResult(AdOutcome.notShown, Future.value(AdOutcome.notShown));
  final AdOutcome outcome;

  /// A timeout is not permission to start/resume media behind a native ad.
  final Future<AdOutcome> settled;
}

/// The observation deadline never releases native presentation ownership.
class InterstitialLifecycle {
  InterstitialLifecycle({Duration timeout = const Duration(seconds: 60)}) {
    _timer = Timer(timeout, () {
      timedOut = true;
      if (!_observed.isCompleted) _observed.complete(AdOutcome.unknown);
    });
  }
  final _observed = Completer<AdOutcome>();
  final _terminal = Completer<AdOutcome>();
  late final Timer _timer;
  bool timedOut = false;
  bool exposed = false;
  bool get finished => _terminal.isCompleted;
  Future<AdOutcome> get settled => _terminal.future;
  Future<AdResult> get result async =>
      AdResult(await _observed.future, settled);
  void impression() {
    exposed = true;
  }

  bool finish(AdOutcome outcome) {
    assert(outcome == AdOutcome.failed || outcome == AdOutcome.dismissed);
    if (finished) return false;
    _timer.cancel();
    _terminal.complete(outcome);
    if (!_observed.isCompleted) _observed.complete(outcome);
    return true;
  }
}
