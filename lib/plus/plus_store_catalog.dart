import 'dart:io';

enum PlusStoreTarget { ios, macos, android }

class PlusPlan {
  const PlusPlan({
    required this.productId,
    required this.billingPeriod,
    this.basePlanId,
  });

  final String productId;
  final String billingPeriod;
  final String? basePlanId;

  static PlusPlan parse(Object? raw, {required bool android}) {
    if (raw is! Map) throw const FormatException('plan_not_configured');
    final productId = raw['productId'];
    final billingPeriod = raw['billingPeriod'];
    final basePlanId = raw['basePlanId'];
    if (productId is! String || productId.trim().isEmpty) {
      throw const FormatException('product_not_configured');
    }
    if (billingPeriod != 'P1M' && billingPeriod != 'P1Y') {
      throw const FormatException('period_not_configured');
    }
    if (android && (basePlanId is! String || basePlanId.trim().isEmpty)) {
      throw const FormatException('base_plan_not_configured');
    }
    return PlusPlan(
      productId: productId,
      billingPeriod: billingPeriod,
      basePlanId: basePlanId is String ? basePlanId : null,
    );
  }
}

class PlusPlatformCatalog {
  const PlusPlatformCatalog({
    required this.monthly,
    required this.annual,
    required this.restorableProductIds,
  });

  final PlusPlan monthly;
  final PlusPlan annual;
  final Set<String> restorableProductIds;

  Set<String> get subscriptionProductIds => {
    monthly.productId,
    annual.productId,
  };
  Set<String> get acceptedProductIds => {
    ...subscriptionProductIds,
    ...restorableProductIds,
  };

  static PlusPlatformCatalog parse(Object? raw, PlusStoreTarget target) {
    if (raw is! Map || raw['available'] == false) {
      throw const FormatException('platform_not_configured');
    }
    final plans = raw['plans'];
    if (plans is! Map) throw const FormatException('plans_not_configured');
    final android = target == PlusStoreTarget.android;
    final monthly = PlusPlan.parse(plans['monthly'], android: android);
    final annual = PlusPlan.parse(plans['annual'], android: android);
    if (monthly.billingPeriod != 'P1M' || annual.billingPeriod != 'P1Y') {
      throw const FormatException('plan_period_mismatch');
    }
    final restore = raw['restorableProductIds'];
    if (restore is! List || restore.any((id) => id is! String)) {
      throw const FormatException('restore_products_not_configured');
    }
    return PlusPlatformCatalog(
      monthly: monthly,
      annual: annual,
      restorableProductIds: restore
          .cast<String>()
          .where((id) => id.trim().isNotEmpty)
          .toSet(),
    );
  }
}

class PlusStoreCatalog {
  const PlusStoreCatalog({
    required this.salesEnabled,
    required this.subscriptionsEnabled,
    required this.platform,
  });

  final bool salesEnabled;
  final bool subscriptionsEnabled;
  final PlusPlatformCatalog platform;

  static PlusStoreCatalog parse(
    Map<String, dynamic> raw,
    PlusStoreTarget target,
  ) {
    if (raw['catalogVersion'] != 3) {
      throw const FormatException('catalog_version_unsupported');
    }
    final platforms = raw['platforms'];
    if (platforms is! Map) {
      throw const FormatException('platforms_not_configured');
    }
    return PlusStoreCatalog(
      salesEnabled: raw['salesEnabled'] == true,
      subscriptionsEnabled: raw['subscriptionsEnabled'] == true,
      platform: PlusPlatformCatalog.parse(platforms[target.name], target),
    );
  }
}

class PlusExternalPlan {
  const PlusExternalPlan({
    required this.amountMinor,
    required this.currency,
    required this.durationDays,
  });

  final int amountMinor;
  final String currency;
  final int durationDays;

  String get displayPrice {
    final amount = amountMinor / 100;
    final value = amount == amount.roundToDouble()
        ? amount.toStringAsFixed(0)
        : amount.toStringAsFixed(2);
    return currency == 'CNY' ? '¥$value' : '$currency $value';
  }

  static PlusExternalPlan parse(Object? raw, {required int durationDays}) {
    if (raw is! Map) throw const FormatException('external_plan_missing');
    final amountMinor = raw['amountMinor'];
    final currency = raw['currency'];
    final duration = raw['durationDays'];
    if (amountMinor is! int || amountMinor <= 0) {
      throw const FormatException('external_amount_invalid');
    }
    if (currency != 'CNY' || duration != durationDays) {
      throw const FormatException('external_plan_invalid');
    }
    return PlusExternalPlan(
      amountMinor: amountMinor,
      currency: currency as String,
      durationDays: duration as int,
    );
  }
}

class PlusExternalCatalog {
  const PlusExternalCatalog({
    required this.salesEnabled,
    required this.monthly,
    required this.annual,
    required this.supportedChannels,
  });

  final bool salesEnabled;
  final PlusExternalPlan monthly;
  final PlusExternalPlan annual;
  final Set<String> supportedChannels;

  PlusExternalPlan plan(bool annual) => annual ? this.annual : monthly;

  static PlusExternalCatalog parse(
    Map<String, dynamic> raw, {
    required String channel,
  }) {
    if (raw['catalogVersion'] != 4) {
      throw const FormatException('catalog_version_unsupported');
    }
    final external = raw['externalCheckout'];
    if (external is! Map) {
      throw const FormatException('external_checkout_missing');
    }
    final channels = external['supportedChannels'];
    final plans = external['plans'];
    if (channels is! List ||
        channels.any((value) => value is! String) ||
        plans is! Map) {
      throw const FormatException('external_catalog_invalid');
    }
    final channelSet = channels.cast<String>().toSet();
    if (!channelSet.contains(channel)) {
      throw const FormatException('external_channel_unsupported');
    }
    return PlusExternalCatalog(
      salesEnabled: external['salesEnabled'] == true,
      monthly: PlusExternalPlan.parse(plans['monthly'], durationDays: 30),
      annual: PlusExternalPlan.parse(plans['annual'], durationDays: 365),
      supportedChannels: channelSet,
    );
  }
}

PlusStoreTarget? currentPlusStoreTarget() {
  if (Platform.isIOS) return PlusStoreTarget.ios;
  if (Platform.isMacOS) return PlusStoreTarget.macos;
  if (Platform.isAndroid) return PlusStoreTarget.android;
  return null;
}
