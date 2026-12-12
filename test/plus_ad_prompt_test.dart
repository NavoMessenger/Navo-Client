import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ads/interstitial_lifecycle.dart';
import 'package:navo/plus/plus_ad_prompt.dart';
import 'package:navo/plus/plus_entitlement_store.dart';

void main() {
  test('quick purchase prompt includes Windows bot checkout', () {
    expect(
      supportsPlusAdPrompt(isAndroid: true, isIOS: false, isMacOS: false),
      true,
    );
    expect(
      supportsPlusAdPrompt(isAndroid: false, isIOS: true, isMacOS: false),
      true,
    );
    expect(
      supportsPlusAdPrompt(isAndroid: false, isIOS: false, isMacOS: true),
      true,
    );
    expect(
      supportsPlusAdPrompt(
        isAndroid: false,
        isIOS: false,
        isMacOS: false,
        isWindows: true,
      ),
      true,
    );
    expect(
      supportsPlusAdPrompt(isAndroid: false, isIOS: false, isMacOS: false),
      false,
    );
  });

  test('Plus blocks every Navo-controlled advertising source', () {
    expect(
      shouldAllowNavoAds(status: PlusStatus.active, verifiedActive: true),
      false,
    );
    expect(
      shouldAllowNavoAds(status: PlusStatus.free, verifiedActive: false),
      true,
    );
    expect(
      shouldAllowNavoAds(status: PlusStatus.unknown, verifiedActive: false),
      false,
      reason: 'unknown entitlement must not flash AdMob or owner ads',
    );
  });
  test(
    'impression keeps media waiting; one real dismissal ends the native lease',
    () async {
      final lifecycle = InterstitialLifecycle();
      var observed = false, resumed = 0;
      unawaited(lifecycle.result.then((_) => observed = true));
      unawaited(lifecycle.settled.then((_) => resumed++));
      lifecycle.impression();
      await Future<void>.delayed(Duration.zero);
      expect(observed, false);
      expect(resumed, 0);
      expect(lifecycle.finished, false);
      expect(lifecycle.finish(AdOutcome.dismissed), true);
      expect(lifecycle.finish(AdOutcome.dismissed), false);
      expect((await lifecycle.result).outcome, AdOutcome.dismissed);
      await lifecycle.settled;
      expect(resumed, 1);
    },
  );
  test('timeout does not resume media or manufacture a dismissal', () async {
    final lifecycle = InterstitialLifecycle(
      timeout: const Duration(milliseconds: 5),
    );
    var resumed = false;
    unawaited(lifecycle.settled.then((_) => resumed = true));
    final result = await lifecycle.result;
    expect(result.outcome, AdOutcome.unknown);
    expect(lifecycle.finished, false);
    expect(resumed, false);
    lifecycle.finish(AdOutcome.dismissed);
    expect(await result.settled, AdOutcome.dismissed);
    expect(
      lifecycle.timedOut,
      true,
      reason: 'late close must not trigger an invitation',
    );
    expect(resumed, true);
  });
  test('failed presentation settles once without claiming success', () async {
    final lifecycle = InterstitialLifecycle();
    lifecycle.finish(AdOutcome.failed);
    expect((await lifecycle.result).outcome, AdOutcome.failed);
    expect(lifecycle.finish(AdOutcome.dismissed), false);
  });
  test(
    'opportunities expire at ten minutes; future timestamps are rejected',
    () {
      var now = DateTime.utc(2026, 9, 14);
      final origin = now;
      final policy = PlusPromptPolicy(clock: () => now);
      expect(policy.opportunityValid(origin), true);
      now = now.add(const Duration(minutes: 10));
      expect(policy.opportunityValid(origin), false);
      expect(
        policy.opportunityValid(now.add(const Duration(seconds: 1))),
        false,
      );
    },
  );
  for (final kind in [AdPlacementKind.preRoll, AdPlacementKind.album]) {
    test('$kind consumes once at the current media route', () {
      final id = Object(),
          event = AdDismissal(Object(), AdPlacement(Object(), kind));
      final opportunity = PlusPromptOpportunity(id);
      expect(opportunity.register(event, eligible: true), false);
      final own = AdDismissal(Object(), AdPlacement(id, kind));
      expect(opportunity.register(own, eligible: false), false);
      expect(opportunity.register(own, eligible: true), true);
      expect(opportunity.register(own, eligible: true), false);
      expect(opportunity.consume(mediaEnded: true, safe: true), false);
      expect(opportunity.consume(mediaEnded: false, safe: true), true);
      expect(opportunity.consume(mediaEnded: false, safe: true), false);
    });
  }
  test('postroll waits through a temporary unsafe delivery point', () {
    final id = Object();
    final opportunity = PlusPromptOpportunity(id);
    opportunity.register(
      AdDismissal(Object(), AdPlacement(id, AdPlacementKind.postRoll)),
      eligible: true,
    );
    expect(opportunity.consume(mediaEnded: true, safe: false), false);
    expect(opportunity.consume(mediaEnded: false, safe: true), false);
    expect(opportunity.pendingFor(mediaEnded: true), true);
    expect(opportunity.consume(mediaEnded: true, safe: true), true);
    expect(opportunity.pending, false);
  });
  test('direct ad close is eligible only at its chat delivery point', () {
    final id = Object();
    final opportunity = PlusPromptOpportunity(id);
    final event = AdDismissal(
      Object(),
      AdPlacement(id, AdPlacementKind.ownerBanner),
      source: AdSource.owner,
    );
    expect(event.source, AdSource.owner);
    expect(event.placement.kind, AdPlacementKind.ownerBanner);
    expect(opportunity.register(event, eligible: true), true);
    final claim = opportunity.take(mediaEnded: false, safe: true);
    expect(claim?.source, AdSource.owner);
    expect(claim?.kind, AdPlacementKind.ownerBanner);
    expect(opportunity.consume(mediaEnded: false, safe: true), false);
  });
  test('each distinct ad dismissal creates its own prompt opportunity', () {
    final id = Object();
    final firstDisplay = Object();
    final opportunity = PlusPromptOpportunity(id);
    expect(
      opportunity.register(
        AdDismissal(firstDisplay, AdPlacement(id, AdPlacementKind.preRoll)),
        eligible: true,
      ),
      true,
    );
    expect(
      opportunity.register(
        AdDismissal(Object(), AdPlacement(id, AdPlacementKind.postRoll)),
        eligible: true,
      ),
      true,
    );
    expect(opportunity.consume(mediaEnded: false, safe: true), true);
    expect(opportunity.consume(mediaEnded: true, safe: true), true);
    expect(
      opportunity.register(
        AdDismissal(firstDisplay, AdPlacement(id, AdPlacementKind.preRoll)),
        eligible: true,
      ),
      false,
      reason: 'duplicate native close callback must remain idempotent',
    );
  });
  test(
    'account/background/dispose cancellation and expiry prevent later prompts',
    () {
      final id = Object();
      var now = DateTime.utc(2026, 9, 14);
      final cancelled = PlusPromptOpportunity(id, clock: () => now);
      final expired = PlusPromptOpportunity(id, clock: () => now);
      for (final opportunity in [cancelled, expired]) {
        opportunity.register(
          AdDismissal(Object(), AdPlacement(id, AdPlacementKind.album)),
          eligible: true,
        );
      }
      cancelled.cancel();
      expect(
        cancelled.register(
          AdDismissal(Object(), AdPlacement(id, AdPlacementKind.postRoll)),
          eligible: true,
        ),
        false,
      );
      expect(cancelled.consume(mediaEnded: false, safe: true), false);
      now = now.add(const Duration(minutes: 10));
      expect(
        expired.consume(mediaEnded: false, safe: true),
        false,
        reason: 'the original dismissal expires independently',
      );
      expired.register(
        AdDismissal(Object(), AdPlacement(id, AdPlacementKind.postRoll)),
        eligible: true,
      );
      expect(
        expired.consume(mediaEnded: true, safe: true),
        true,
        reason: 'a later real dismissal receives its own fresh opportunity',
      );
    },
  );
}
