import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/link_handler.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../legal/legal_urls.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import 'plus_entitlement_store.dart';
import 'plus_identity_service.dart';
import 'plus_purchase_service.dart';
import 'plus_runtime.dart';

String plusText(String key) => AppStrings.t(key);

class PlusView extends StatefulWidget {
  const PlusView({super.key});
  @override
  State<PlusView> createState() => _PlusViewState();
}

class _PlusViewState extends State<PlusView> {
  StreamSubscription<int>? _accounts;
  String _name = '';
  String? _telegramId;
  int _accountGeneration = 0;
  String? _initializationError;
  late final _changes = Listenable.merge([
    PlusIdentityService.shared,
    PlusEntitlementStore.shared,
    PlusPurchaseService.shared,
  ]);

  @override
  void initState() {
    super.initState();
    _accounts = TdClient.shared.onActiveClientChanged.listen((_) {
      PlusIdentityService.shared.cancelAutomaticVerification();
      unawaited(_loadAccount());
    });
    unawaited(_loadAccount());
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await PlusRuntime.shared.initialize();
      if (mounted) setState(() => _initializationError = null);
    } catch (_) {
      if (mounted) setState(() => _initializationError = 'plusUnavailable');
    }
  }

  Future<void> _loadAccount() async {
    final generation = ++_accountGeneration;
    if (mounted) {
      setState(() {
        _name = '';
        _telegramId = null;
      });
    }
    try {
      final me = await PlusIdentityService.shared.currentAccount();
      if (!mounted || generation != _accountGeneration) return;
      setState(() {
        _telegramId = me['id']?.toString();
        _name = [
          me['first_name'],
          me['last_name'],
        ].whereType<String>().where((s) => s.isNotEmpty).join(' ');
      });
      unawaited(_verifyCurrentAccount(generation));
    } catch (_) {
      /* Purchase retries account lookup; no background verification. */
    }
  }

  Future<void> _verifyCurrentAccount(int generation) async {
    try {
      await PlusIdentityService.shared.ensureCurrentAccount(
        isCurrent: () => mounted && generation == _accountGeneration,
      );
      if (!mounted || generation != _accountGeneration) return;
      await PlusEntitlementStore.shared.refresh();
    } catch (_) {
      // Purchase and restore expose actionable verification errors. Opening
      // the page stays best effort so an unavailable Bot cannot block it.
    }
  }

  @override
  void dispose() {
    PlusIdentityService.shared.cancelAutomaticVerification();
    unawaited(_accounts?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: opaqueSurfaceColor(context),
    body: ChatWallpaperLayer(
      child: Column(
        children: [
          const NavHeader(title: 'Navo Plus'),
          Expanded(
            child: SafeArea(
              top: false,
              child: ListenableBuilder(
                listenable: _changes,
                builder: (context, _) {
                  final purchase = PlusPurchaseService.shared;
                  final identity = PlusIdentityService.shared;
                  final entitlement = PlusEntitlementStore.shared;
                  final error = _initializationError ?? purchase.error;
                  final knownErrors = {
                    'plusVerificationTimeout',
                    'plusVerificationFailed',
                    'plusVerificationCancelled',
                    'plusAccountUnavailable',
                    'plusAccountMismatch',
                    'plusPurchaseOwned',
                    'plusPurchaseRetry',
                    'plusRequestFailed',
                    'plusUnavailable',
                  };
                  return PlusOffer(
                    active: entitlement.active,
                    shared: entitlement.sharedFromDeviceAccount,
                    sharedSource:
                        entitlement.sourceDisplayName ??
                        entitlement.sourceTelegramId,
                    lifetime: entitlement.lifetime,
                    expiresAt: entitlement.expiresAt,
                    annualPrice: purchase.annualPrice,
                    monthlyPrice: purchase.monthlyPrice,
                    planStatus: plusText(
                      purchase.productStatus == 'plusProductReady'
                          ? 'plusProductNotFound'
                          : purchase.productStatus,
                    ),
                    period: purchase.period,
                    onPeriod: purchase.selectPeriod,
                    onManage: entitlement.subscriptionStore == null
                        ? null
                        : () async {
                            if (entitlement.subscriptionStore == 'external') {
                              await openLink(
                                context,
                                'https://t.me/hisou_bot?start=plusmanage',
                              );
                              return;
                            }
                            final uri =
                                entitlement.subscriptionStore == 'google'
                                ? Uri.https(
                                    'play.google.com',
                                    '/store/account/subscriptions',
                                    {
                                      'sku':
                                          entitlement.subscriptionProduct ??
                                          purchase.googleManageProductId ??
                                          '',
                                      'package': LegalUrls.playStorePackageId,
                                    },
                                  )
                                : Uri.parse(
                                    'https://apps.apple.com/account/subscriptions',
                                  );
                            try {
                              if (!await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              )) {
                                throw StateError('unavailable');
                              }
                            } catch (_) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(plusText('plusManageFailed')),
                                  ),
                                );
                              }
                            }
                          },
                    sandbox:
                        entitlement.active &&
                        (entitlement.sharedFromDeviceAccount
                            ? entitlement.environment == 'sandbox'
                            : entitlement.currentAccountSandbox),
                    accountName: entitlement.active
                        ? (identity.displayName ?? identity.telegramId ?? _name)
                        : _name,
                    price: purchase.selectedPrice,
                    fixedTerm: purchase.usesBotCheckout,
                    supported: purchase.supported,
                    busy: purchase.busy,
                    phase: purchase.phase,
                    needsVerification: purchase.needsVerification,
                    discloseVerification:
                        !identity.signedIn ||
                        identity.telegramId != _telegramId,
                    status: error == null
                        ? (purchase.channelNotice != null
                              ? plusText(purchase.channelNotice!)
                              : purchase.selectedPrice == null &&
                                    purchase.supported
                              ? plusText(purchase.productStatus)
                              : null)
                        : plusText(
                            knownErrors.contains(error)
                                ? error
                                : 'plusRequestFailed',
                          ),
                    onBuy: () => purchase.buy(
                      period: purchase.period,
                      isCurrent: () => mounted,
                      openBotLink: (url) => openLink(context, url),
                    ),
                    onRestore: () => purchase.restore(isCurrent: () => mounted),
                    onRetry: () async {
                      if (purchase.needsVerification) {
                        await purchase.retryPending();
                        await PlusEntitlementStore.shared.refresh();
                        return;
                      }
                      await _initialize();
                      await _loadAccount();
                      await purchase.loadProduct();
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Static artwork is const and independent of purchase/listener updates.
class PlusOffer extends StatelessWidget {
  const PlusOffer({
    super.key,
    required this.active,
    this.shared = false,
    this.sharedSource,
    required this.sandbox,
    required this.accountName,
    required this.price,
    required this.supported,
    required this.busy,
    required this.discloseVerification,
    required this.status,
    required this.onBuy,
    required this.onRestore,
    required this.onRetry,
    this.phase = PlusPurchasePhase.idle,
    this.needsVerification = false,
    this.lifetime = false,
    this.expiresAt,
    this.annualPrice,
    this.monthlyPrice,
    this.planStatus,
    this.period = PlusBillingPeriod.annual,
    this.onPeriod,
    this.onManage,
    this.fixedTerm = false,
  });
  final bool active,
      sandbox,
      supported,
      busy,
      discloseVerification,
      needsVerification;
  final bool shared;
  final String? sharedSource;
  final bool lifetime;
  final bool fixedTerm;
  final DateTime? expiresAt;
  final String? annualPrice, monthlyPrice;
  final String? planStatus;
  final PlusBillingPeriod period;
  final ValueChanged<PlusBillingPeriod>? onPeriod;
  final VoidCallback? onManage;
  final PlusPurchasePhase phase;
  final String accountName;
  final String? price, status;
  final VoidCallback onBuy, onRestore, onRetry;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, _) {
      final panel = _purchasePanel(context);
      final artwork = active
          ? _PlusActiveHero(lifetime: lifetime)
          : const _PlusSalesHero();
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            key: ValueKey(
              active ? 'plus-active-scroll' : 'plus-content-scroll',
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              artwork,
              const SizedBox(height: 16),
              panel,
              if (!active) ...[
                const SizedBox(height: 24),
                const _PlusComparison(),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _planOption(
    BuildContext context,
    PlusBillingPeriod value,
    String? amount,
  ) {
    final annual = value == PlusBillingPeriod.annual;
    final selected = period == value;
    return Semantics(
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          key: ValueKey('plus-plan-${value.name}'),
          selected: selected,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          leading: Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_off,
          ),
          title: Text(plusText(annual ? 'plusAnnual' : 'plusMonthly')),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (annual) Text(plusText('plusRecommended')),
              Text(
                amount == null
                    ? (planStatus ?? plusText('plusProductLoading'))
                    : '$amount ${plusText(annual ? 'plusBilledAnnually' : 'plusBilledMonthly')}',
              ),
            ],
          ),
          onTap: busy || amount == null ? null : () => onPeriod?.call(value),
        ),
      ),
    );
  }

  Widget _purchasePanel(BuildContext context) {
    final theme = Theme.of(context);
    final phaseKey = switch (phase) {
      PlusPurchasePhase.verifyingAccount => 'plusPhaseIdentity',
      PlusPurchasePhase.waitingStore => 'plusPhaseStore',
      PlusPurchasePhase.pendingPayment => 'plusPhasePending',
      PlusPurchasePhase.confirming => 'plusPhaseConfirm',
      PlusPurchasePhase.idle => null,
    };
    final colors = theme.colorScheme;
    return DecoratedBox(
      key: const ValueKey('plus-purchase-panel'),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active && !lifetime && expiresAt != null)
              Text(
                '${plusText('plusAccessUntil')} ${MaterialLocalizations.of(context).formatMediumDate(expiresAt!.toLocal())}',
                textAlign: TextAlign.center,
              ),
            if (active) ...[
              Text(
                shared
                    ? AppStrings.t(AppStringKeys.discoveryShared)
                    : sandbox
                    ? AppStrings.t(AppStringKeys.discoverySandbox)
                    : AppStrings.t(AppStringKeys.discoveryCanSync),
                textAlign: TextAlign.center,
              ),
              if (shared)
                TextButton.icon(
                  onPressed: busy ? null : onRestore,
                  icon: const Icon(Icons.verified_user_outlined),
                  label: Text(AppStrings.t(AppStringKeys.discoveryRestore)),
                ),
              const SizedBox(height: 10),
            ],
            if (active && shared) ...[
              Text(
                '${plusText('plusSharedByDeviceAccount')} ${sharedSource?.isNotEmpty == true ? sharedSource : plusText('plusCurrentAccount')}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (!active && supported && onPeriod != null) ...[
              _planOption(context, PlusBillingPeriod.annual, annualPrice),
              const SizedBox(height: 8),
              _planOption(context, PlusBillingPeriod.monthly, monthlyPrice),
              const SizedBox(height: 12),
            ],
            if (!active && supported)
              SizedBox(
                width: double.infinity,
                child: NavoGlassButton(
                  key: const ValueKey('plus-buy-button'),
                  prominent: true,
                  foregroundColor: Colors.white,
                  height: 52,
                  borderRadius: 14,
                  onPressed: busy || price == null || needsVerification
                      ? null
                      : onBuy,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (busy ||
                          (price == null &&
                              status == plusText('plusProductLoading'))) ...[
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Flexible(
                        child: Text(
                          '${plusText('plusBuy')}${price == null ? '' : ' · $price ${plusText(period == PlusBillingPeriod.annual ? 'plusPerYear' : 'plusPerMonth')}'}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (!active) ...[
              const SizedBox(height: 10),
              Text(
                plusText(
                  fixedTerm
                      ? 'plusFixedTermDisclosure'
                      : 'plusRenewalDisclosure',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 14),
            if (!active)
              Text(
                '${plusText('plusPurchaseAccount')} ${accountName.isEmpty ? plusText('plusCurrentAccount') : accountName}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (!active && discloseVerification)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  plusText('plusAutoVerificationNotice'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            if (phaseKey != null || status != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    phaseKey == null ? status! : plusText(phaseKey),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            if (!active &&
                supported &&
                price == null &&
                !busy &&
                status != plusText('plusProductLoading'))
              TextButton(
                onPressed: onRetry,
                child: Text(plusText('plusReloadProduct')),
              ),
            if (!active && needsVerification) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: NavoGlassButton(
                  prominent: true,
                  key: const ValueKey('plus-complete-purchase'),
                  onPressed: busy ? null : onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 19),
                  label: plusText('plusCompletePurchase'),
                ),
              ),
            ],
            if (!lifetime && onManage != null)
              TextButton(
                onPressed: busy ? null : onManage,
                child: Text(
                  plusText(fixedTerm ? 'plusManageExternal' : 'plusManage'),
                ),
              ),
            const SizedBox(height: 2),
            if (!active)
              SizedBox(
                width: double.infinity,
                height: 44,
                child: TextButton.icon(
                  onPressed: busy ? null : onRestore,
                  icon: const Icon(Icons.restore_rounded, size: 19),
                  label: Text(
                    plusText(
                      supported && !fixedTerm
                          ? 'plusRestore'
                          : 'plusRestoreEntitlement',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            if (sandbox)
              Text(
                plusText('plusSandbox'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                TextButton(
                  onPressed: () =>
                      unawaited(openLink(context, LegalUrls.privacyPolicy)),
                  child: Text(AppStrings.t(AppStringKeys.aboutPrivacyPolicy)),
                ),
                TextButton(
                  onPressed: () =>
                      unawaited(openLink(context, LegalUrls.termsOfService)),
                  child: Text(AppStrings.t(AppStringKeys.aboutTermsOfService)),
                ),
              ],
            ),
            Text(
              plusText('plusAdScope'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlusActiveHero extends StatelessWidget {
  const _PlusActiveHero({required this.lifetime});
  final bool lifetime;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 44),
    child: Column(
      children: [
        NavoReveal(
          child: Icon(
            Icons.verified_rounded,
            size: 72,
            color: context.colors.linkBlue,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          plusText(lifetime ? 'plusLifetime' : 'plusActive'),
          style: Theme.of(context).textTheme.headlineMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(plusText('plusActiveDescription'), textAlign: TextAlign.center),
      ],
    ),
  );
}

class _PlusSalesHero extends StatelessWidget {
  const _PlusSalesHero();
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Container(
        key: const ValueKey('plus-sales-hero'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(24, 26, 24, 28),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.sheet),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: AppTheme.actionGradient,
          ),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .18),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.forum_rounded,
                size: 36,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              plusText('plusHeadline'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              plusText('plusDescription'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ],
        ),
      ),
    ],
  );
}

class _PlusComparison extends StatelessWidget {
  const _PlusComparison();
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final vertical =
          c.maxWidth < 560 || MediaQuery.textScalerOf(context).scale(16) > 23;
      return Column(
        children: [
          Text(
            plusText('plusPreviewLabel'),
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          if (vertical)
            const Column(
              children: [
                _ExampleChat(plus: false),
                SizedBox(height: 12),
                _ExampleChat(plus: true),
              ],
            )
          else
            const IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _ExampleChat(plus: false)),
                  SizedBox(width: 16),
                  Expanded(child: _ExampleChat(plus: true)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _ExampleChat extends StatelessWidget {
  const _ExampleChat({required this.plus});
  final bool plus;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: plus ? context.colors.linkBlue : colors.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            plusText(plus ? 'plusPreviewAfter' : 'plusPreviewBefore'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: plus ? context.colors.linkBlue : colors.onSurface,
            ),
          ),
          const SizedBox(height: 14),
          _bubble(context, plusText('plusDemoMessageOne'), false),
          const SizedBox(height: 8),
          _bubble(context, plusText('plusDemoMessageTwo'), true),
          if (!plus) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                plusText('plusDemoAd'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bubble(BuildContext context, String text, bool outgoing) => Align(
    alignment: outgoing ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: outgoing
            ? Theme.of(context).colorScheme.primaryContainer
            : Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    ),
  );
}
