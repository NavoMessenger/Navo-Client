import 'dart:async';
import '../components/app_icons.dart';
import '../theme/app_theme.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../ads/video_interstitial_controller.dart';
import '../chat/link_handler.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../legal/legal_urls.dart';
import '../tdlib/td_client.dart';
import 'plus_entitlement_store.dart';
import 'plus_identity_service.dart';
import 'plus_purchase_service.dart';

String _plusText(String key) => AppStrings.t(key);

@visibleForTesting
bool supportsPlusAdPrompt({
  required bool isAndroid,
  required bool isIOS,
  required bool isMacOS,
  bool isWindows = false,
}) => isAndroid || isIOS || isMacOS || isWindows;

class PlusPromptPolicy {
  PlusPromptPolicy({DateTime Function()? clock}) : now = clock ?? DateTime.now;
  final DateTime Function() now;
  bool opportunityValid(DateTime created) =>
      now().difference(created) >= Duration.zero &&
      now().difference(created) < const Duration(minutes: 10);
}

class PlusPromptClaim {
  const PlusPromptClaim({
    required this.createdAt,
    required this.source,
    required this.kind,
  });

  final DateTime createdAt;
  final AdSource source;
  final AdPlacementKind kind;
}

/// One prompt opportunity per real ad dismissal. Display IDs remain deduplicated
/// because native SDKs may deliver the same close callback more than once.
class PlusPromptOpportunity {
  PlusPromptOpportunity(this.sessionId, {DateTime Function()? clock})
    : policy = PlusPromptPolicy(clock: clock);
  final Object sessionId;
  final PlusPromptPolicy policy;
  final _seen = <Object>{};
  final List<PlusPromptClaim> _pending = [];
  bool _cancelled = false;
  bool get pending => !_cancelled && _pending.isNotEmpty;
  bool pendingFor({required bool mediaEnded}) =>
      !_cancelled &&
      _pending.any(
        (item) => mediaEnded
            ? item.kind == AdPlacementKind.postRoll
            : item.kind != AdPlacementKind.postRoll,
      );
  bool register(AdDismissal event, {required bool eligible}) {
    if (_cancelled ||
        !eligible ||
        event.placement.sessionId != sessionId ||
        !_seen.add(event.displayId)) {
      return false;
    }
    _pending.add(
      PlusPromptClaim(
        createdAt: policy.now(),
        source: event.source,
        kind: event.placement.kind,
      ),
    );
    return true;
  }

  PlusPromptClaim? take({required bool mediaEnded, required bool safe}) {
    if (!pending) return null;
    final index = _pending.indexWhere(
      (item) => mediaEnded
          ? item.kind == AdPlacementKind.postRoll
          : item.kind != AdPlacementKind.postRoll,
    );
    if (index < 0) return null;
    final item = _pending[index];
    if (!policy.opportunityValid(item.createdAt)) {
      _pending.removeAt(index);
      return null;
    }
    // Native ads can return their dismissal callback before Flutter has
    // resumed. A temporary unsafe state defers this exact close instead of
    // silently losing it.
    if (!safe) return null;
    _pending.removeAt(index);
    return item;
  }

  bool consume({required bool mediaEnded, required bool safe}) {
    return take(mediaEnded: mediaEnded, safe: safe) != null;
  }

  void cancel() {
    _cancelled = true;
    _pending.clear();
  }
}

class PlusAdPrompt {
  static Future<void> _serial = Future<void>.value();
  static bool get available {
    final entitlement = PlusEntitlementStore.shared;
    final purchase = PlusPurchaseService.shared;
    return supportsPlusAdPrompt(
          isAndroid: Platform.isAndroid,
          isIOS: Platform.isIOS,
          isMacOS: Platform.isMacOS,
          isWindows: Platform.isWindows,
        ) &&
        !entitlement.active &&
        (entitlement.status == PlusStatus.free ||
            entitlement.status == PlusStatus.revoked) &&
        purchase.supported &&
        !purchase.needsVerification;
  }

  static Future<void> present(
    PlusMediaSession session,
    BuildContext context,
    bool Function() safe,
    PlusPromptClaim claim,
  ) async {
    if (!available) return;
    final previous = _serial;
    final turn = Completer<void>();
    _serial = turn.future;
    try {
      await previous.catchError((Object _) {});
      if (!session.opportunity.policy.opportunityValid(claim.createdAt) ||
          !session.valid ||
          !available ||
          !context.mounted ||
          !safe()) {
        return;
      }
      if (kDebugMode) {
        debugPrint(
          '[Navo][plus] ad_close prompt_shown=true '
          'source=${claim.source.name} placement=${claim.kind.name}',
        );
      }
      await showGlassSheet<void>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        requestFocus: false,
        scrollMode: OverlayScrollMode.content,
        builder: (sheetContext) {
          session.sheetContext = sheetContext;
          return PlusInvitation(
            onBuy: (period) async {
              if (!context.mounted || !session.valid) return;
              await PlusPurchaseService.shared.buy(
                period: period,
                isCurrent: () => context.mounted && session.valid,
                openBotLink: (url) => openLink(context, url),
              );
            },
            onRestore: () => PlusPurchaseService.shared.restore(
              isCurrent: () => context.mounted && session.valid,
            ),
            onRetry: () => PlusPurchaseService.shared.needsVerification
                ? PlusPurchaseService.shared.retryPending()
                : PlusPurchaseService.shared.loadProduct(),
          );
        },
      );
    } catch (_) {
      // A promotion must never block content when storage/navigation fails.
    } finally {
      session.sheetContext = null;
      if (!turn.isCompleted) turn.complete();
    }
  }
}

/// Owned by one chat -> media route invocation, not a reusable message/file ID.
class PlusMediaSession with WidgetsBindingObserver {
  PlusMediaSession({required this.chatContext, required this.sourceValid})
    : clientId = TdClient.shared.requestClientId {
    opportunity = PlusPromptOpportunity(id);
    WidgetsBinding.instance.addObserver(this);
    _ads = VideoInterstitialController.dismissals.listen(_closed);
    _accounts = TdClient.shared.onActiveClientChanged.listen((activeClientId) {
      if (activeClientId != clientId) cancel();
    });
    PlusEntitlementStore.shared.addListener(_entitlementChanged);
  }
  final BuildContext chatContext;
  final bool Function() sourceValid;
  final int clientId;
  final id = Object();
  late final StreamSubscription<AdDismissal> _ads;
  late final StreamSubscription<int> _accounts;
  bool _cancelled = false, _disposed = false;
  final Set<bool> _flushInFlight = <bool>{};
  late final PlusPromptOpportunity opportunity;
  BuildContext? _mediaContext, sheetContext;
  bool get identityValid =>
      !_cancelled &&
      chatContext.mounted &&
      sourceValid() &&
      TdClient.shared.requestClientId == clientId;
  bool get valid =>
      identityValid &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  String get invalidReason {
    if (_cancelled) return 'cancelled';
    if (!chatContext.mounted) return 'chat_unmounted';
    if (!sourceValid()) return 'source_invalid';
    if (TdClient.shared.requestClientId != clientId) return 'account_changed';
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return 'temporarily_inactive';
    }
    return 'valid';
  }

  AdPlacement placement(AdPlacementKind kind, BuildContext context) {
    _mediaContext = context;
    return AdPlacement(id, kind);
  }

  void _closed(AdDismissal event) {
    if (!opportunity.register(
      event,
      // A native fullscreen ad temporarily backgrounds the Flutter surface.
      // Preserve the close while the owning account/page is still valid, then
      // deliver it once Flutter is visible and safe again.
      eligible: identityValid && PlusAdPrompt.available,
    )) {
      if (kDebugMode) {
        debugPrint(
          '[Navo][plus] ad_close received=true prompt_registered=false '
          'placement=${event.placement.kind.name} valid=$valid '
          'reason=$invalidReason available=${PlusAdPrompt.available}',
        );
      }
      return;
    }
    if (kDebugMode) {
      debugPrint(
        '[Navo][plus] ad_close received=true prompt_registered=true '
        'source=${event.source.name} placement=${event.placement.kind.name}',
      );
    }
    final context = _mediaContext;
    if (context != null) {
      unawaited(
        _flush(
          context,
          media: event.placement.kind == AdPlacementKind.postRoll,
        ),
      );
    }
  }

  bool _safe(BuildContext context) =>
      valid && context.mounted && !VideoInterstitialController.presenting;

  Future<void> _flush(BuildContext context, {bool media = false}) async {
    if (!opportunity.pendingFor(mediaEnded: media) ||
        !_flushInFlight.add(media)) {
      return;
    }
    try {
      // Wait for the native dismissal / Flutter route transition to settle.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!context.mounted || !identityValid) return;
      final safe = _safe(context);
      if (!safe) {
        if (kDebugMode) {
          debugPrint(
            '[Navo][plus] ad_close prompt_deferred=true '
            'placement=${media ? 'postRoll' : 'media'} '
            'reason=$invalidReason',
          );
        }
        return;
      }
      final claim = opportunity.take(mediaEnded: media, safe: true);
      if (claim == null) return;
      await PlusAdPrompt.present(this, context, () => _safe(context), claim);
    } finally {
      _flushInFlight.remove(media);
      if (opportunity.pending && identityValid) {
        scheduleMicrotask(_retryPending);
      }
    }
  }

  void _retryPending() {
    if (!identityValid || !opportunity.pending) return;
    final mediaContext = _mediaContext;
    final context = mediaContext != null && mediaContext.mounted
        ? mediaContext
        : chatContext;
    if (opportunity.pendingFor(mediaEnded: false)) {
      unawaited(_flush(context));
    }
    if (opportunity.pendingFor(mediaEnded: true)) {
      unawaited(_flush(context, media: true));
    }
  }

  Future<void> returnedToChat() async {
    await _flush(chatContext);
  }

  /// Records a close button or dismiss gesture from an ad already hosted by
  /// the chat page. Unlike media ads, its safe delivery point is this page.
  Future<void> directAdDismissed({
    required AdSource source,
    required AdPlacementKind kind,
    Object? displayId,
  }) async {
    final event = AdDismissal(
      displayId ?? Object(),
      AdPlacement(id, kind),
      source: source,
    );
    if (!opportunity.register(
      event,
      eligible: valid && PlusAdPrompt.available,
    )) {
      return;
    }
    await _flush(chatContext);
  }

  void _entitlementChanged() {
    if (PlusEntitlementStore.shared.active) cancel();
  }

  void cancel() {
    _cancelled = true;
    opportunity.cancel();
    final context = sheetContext;
    if (context != null &&
        context.mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _retryPending();
    } else if (state == AppLifecycleState.detached) {
      cancel();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancel();
    unawaited(_ads.cancel());
    unawaited(_accounts.cancel());
    PlusEntitlementStore.shared.removeListener(_entitlementChanged);
    WidgetsBinding.instance.removeObserver(this);
  }
}

class PlusMediaScope extends InheritedWidget {
  const PlusMediaScope({
    super.key,
    required this.session,
    required super.child,
  });
  final PlusMediaSession session;
  static PlusMediaSession? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlusMediaScope>()?.session;
  @override
  bool updateShouldNotify(PlusMediaScope oldWidget) => false;
}

class PlusInvitation extends StatefulWidget {
  const PlusInvitation({
    super.key,
    required this.onBuy,
    required this.onRestore,
    required this.onRetry,
    this.onShown,
    this.annualPrice,
    this.monthlyPrice,
  });
  final Future<void> Function(PlusBillingPeriod) onBuy;
  final Future<void> Function() onRestore;
  final Future<void> Function() onRetry;
  final VoidCallback? onShown;
  final String? annualPrice;
  final String? monthlyPrice;
  @override
  State<PlusInvitation> createState() => _PlusInvitationState();
}

class _PlusInvitationState extends State<PlusInvitation> {
  PlusBillingPeriod _period = PlusBillingPeriod.annual;
  String _accountName = '';

  @override
  void initState() {
    super.initState();
    unawaited(_loadAccount());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onShown?.call();
    });
  }

  Future<void> _loadAccount() async {
    try {
      final account = await PlusIdentityService.shared.currentAccount();
      final name = [
        account['first_name'],
        account['last_name'],
      ].whereType<String>().where((part) => part.isNotEmpty).join(' ');
      if (mounted) setState(() => _accountName = name);
    } catch (_) {
      // The purchase action performs the authoritative account verification.
    }
  }

  Widget _plan(
    BuildContext context,
    PlusBillingPeriod period,
    String? price,
    String status,
    bool busy,
  ) {
    final annual = period == PlusBillingPeriod.annual;
    final selected = _period == period;
    return Semantics(
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          key: ValueKey('plus-quick-plan-${period.name}'),
          selected: selected,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.control),
            side: BorderSide(
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          leading: Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_off,
          ),
          title: Text(_plusText(annual ? 'plusAnnual' : 'plusMonthly')),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (annual) Text(_plusText('plusRecommended')),
              Text(
                price == null
                    ? status
                    : '$price ${_plusText(annual ? 'plusBilledAnnually' : 'plusBilledMonthly')}',
              ),
            ],
          ),
          onTap: busy || price == null
              ? null
              : () {
                  if (kDebugMode) {
                    debugPrint(
                      '[Navo][plus] quick_purchase selection=${period.name}',
                    );
                  }
                  setState(() => _period = period);
                },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final purchase = PlusPurchaseService.shared;
    return AnimatedBuilder(
      animation: purchase,
      builder: (context, _) {
        final annualPrice = widget.annualPrice ?? purchase.annualPrice;
        final monthlyPrice = widget.monthlyPrice ?? purchase.monthlyPrice;
        final selectedPrice = _period == PlusBillingPeriod.annual
            ? annualPrice
            : monthlyPrice;
        final phaseKey = switch (purchase.phase) {
          PlusPurchasePhase.verifyingAccount => 'plusPhaseIdentity',
          PlusPurchasePhase.waitingStore => 'plusPhaseStore',
          PlusPurchasePhase.pendingPayment => 'plusPhasePending',
          PlusPurchasePhase.confirming => 'plusPhaseConfirm',
          PlusPurchasePhase.idle => null,
        };
        final productStatus = _plusText(purchase.productStatus);
        final status = phaseKey == null
            ? purchase.error == null
                  ? (selectedPrice == null ? productStatus : null)
                  : _plusText(purchase.error!)
            : _plusText(phaseKey);
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .84,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 40,
                  color: context.colors.linkBlue,
                ),
                const SizedBox(height: 16),
                Text(
                  _plusText('plusInvitationTitle'),
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(_plusText('plusDescription'), textAlign: TextAlign.center),
                const SizedBox(height: 16),
                _plan(
                  context,
                  PlusBillingPeriod.annual,
                  annualPrice,
                  productStatus,
                  purchase.busy,
                ),
                const SizedBox(height: 8),
                _plan(
                  context,
                  PlusBillingPeriod.monthly,
                  monthlyPrice,
                  productStatus,
                  purchase.busy,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: NavoGlassButton(
                    key: const ValueKey('plus-quick-buy'),
                    prominent: true,
                    foregroundColor: Colors.white,
                    onPressed:
                        purchase.busy ||
                            selectedPrice == null ||
                            purchase.needsVerification
                        ? null
                        : () => widget.onBuy(_period),
                    child: Text(
                      '${_plusText('plusBuy')}${selectedPrice == null ? '' : ' · $selectedPrice ${_plusText(_period == PlusBillingPeriod.annual ? 'plusPerYear' : 'plusPerMonth')}'}',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _plusText(
                    purchase.usesBotCheckout
                        ? 'plusFixedTermDisclosure'
                        : 'plusRenewalDisclosure',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Text(
                  '${_plusText('plusPurchaseAccount')} ${_accountName.isEmpty ? _plusText('plusCurrentAccount') : _accountName}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (!PlusIdentityService.shared.signedIn)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _plusText('plusAutoVerificationNotice'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (status != null) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(status, textAlign: TextAlign.center),
                  ),
                ],
                if (purchase.needsVerification)
                  TextButton.icon(
                    key: const ValueKey('plus-quick-complete-purchase'),
                    onPressed: purchase.busy ? null : widget.onRetry,
                    icon: const Icon(NavoGlyph.arrowsRotate, size: 18),
                    label: Text(_plusText('plusCompletePurchase')),
                  )
                else if (selectedPrice == null && !purchase.busy)
                  TextButton(
                    onPressed: widget.onRetry,
                    child: Text(_plusText('plusReloadProduct')),
                  ),
                TextButton.icon(
                  onPressed: purchase.busy ? null : widget.onRestore,
                  icon: const Icon(Icons.restore_rounded, size: 18),
                  label: Text(_plusText('plusRestore')),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(_plusText('plusNotNow')),
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () =>
                          unawaited(openLink(context, LegalUrls.privacyPolicy)),
                      child: Text(
                        AppStrings.t(AppStringKeys.aboutPrivacyPolicy),
                      ),
                    ),
                    TextButton(
                      onPressed: () => unawaited(
                        openLink(context, LegalUrls.termsOfService),
                      ),
                      child: Text(
                        AppStrings.t(AppStringKeys.aboutTermsOfService),
                      ),
                    ),
                  ],
                ),
                Text(
                  _plusText('plusAdScope'),
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
