import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_store_catalog.dart';

Map<String, dynamic> response() => {
  'catalogVersion': 3,
  'salesEnabled': true,
  'subscriptionsEnabled': true,
  'platforms': {
    'ios': {
      'available': true,
      'plans': {
        'monthly': {'productId': 'ios.monthly', 'billingPeriod': 'P1M'},
        'annual': {'productId': 'ios.annual', 'billingPeriod': 'P1Y'},
      },
      'restorableProductIds': ['ios.legacy'],
    },
    'macos': {
      'available': true,
      'plans': {
        'monthly': {'productId': 'mac.monthly', 'billingPeriod': 'P1M'},
        'annual': {'productId': 'mac.annual', 'billingPeriod': 'P1Y'},
      },
      'restorableProductIds': ['mac.legacy'],
    },
    'android': {
      'available': true,
      'plans': {
        'monthly': {
          'productId': 'android.subscription',
          'basePlanId': 'month',
          'billingPeriod': 'P1M',
        },
        'annual': {
          'productId': 'android.subscription',
          'basePlanId': 'year',
          'billingPeriod': 'P1Y',
        },
      },
      'restorableProductIds': ['android.legacy'],
    },
  },
};

void main() {
  test('selects independent iOS, macOS and Android mappings', () {
    expect(
      PlusStoreCatalog.parse(
        response(),
        PlusStoreTarget.ios,
      ).platform.monthly.productId,
      'ios.monthly',
    );
    expect(
      PlusStoreCatalog.parse(
        response(),
        PlusStoreTarget.macos,
      ).platform.annual.productId,
      'mac.annual',
    );
    expect(
      PlusStoreCatalog.parse(
        response(),
        PlusStoreTarget.android,
      ).platform.monthly.basePlanId,
      'month',
    );
  });

  test('fails closed for old, missing and malformed catalogs', () {
    expect(
      () => PlusStoreCatalog.parse({'catalogVersion': 2}, PlusStoreTarget.ios),
      throwsFormatException,
    );
    final missing = response();
    (missing['platforms'] as Map)['ios'] = {'available': false};
    expect(
      () => PlusStoreCatalog.parse(missing, PlusStoreTarget.ios),
      throwsFormatException,
    );
    final badPeriod = response();
    (((badPeriod['platforms'] as Map)['android'] as Map)['plans']
        as Map)['monthly'] = {
      'productId': 'android.subscription',
      'basePlanId': 'month',
      'billingPeriod': 'P1Y',
    };
    expect(
      () => PlusStoreCatalog.parse(badPeriod, PlusStoreTarget.android),
      throwsFormatException,
    );
  });

  test('parses fixed-term v4 bot checkout without payment methods', () {
    final catalog = PlusExternalCatalog.parse({
      'catalogVersion': 4,
      'externalCheckout': {
        'salesEnabled': true,
        'supportedChannels': ['windows', 'android_non_play'],
        'plans': {
          'monthly': {
            'amountMinor': 600,
            'currency': 'CNY',
            'durationDays': 30,
          },
          'annual': {
            'amountMinor': 4800,
            'currency': 'CNY',
            'durationDays': 365,
          },
        },
      },
    }, channel: 'windows');
    expect(catalog.salesEnabled, isTrue);
    expect(catalog.monthly.displayPrice, '¥6');
    expect(catalog.annual.displayPrice, '¥48');
    expect(catalog.monthly.durationDays, 30);
  });

  test('v4 bot checkout ignores unknown future payment methods', () {
    final raw = {
      'catalogVersion': 4,
      'externalCheckout': {
        'salesEnabled': true,
        'supportedChannels': ['windows'],
        'paymentMethods': ['stripe', 'future_pay'],
        'plans': {
          'monthly': {
            'amountMinor': 600,
            'currency': 'CNY',
            'durationDays': 30,
          },
          'annual': {
            'amountMinor': 4800,
            'currency': 'CNY',
            'durationDays': 365,
          },
        },
      },
    };
    expect(
      PlusExternalCatalog.parse(raw, channel: 'windows').salesEnabled,
      isTrue,
    );
  });

  test('v4 bot checkout fails closed for bad channel and term', () {
    Map<String, dynamic> catalog() => {
      'catalogVersion': 4,
      'externalCheckout': {
        'salesEnabled': true,
        'supportedChannels': ['windows'],
        'plans': {
          'monthly': {
            'amountMinor': 600,
            'currency': 'CNY',
            'durationDays': 30,
          },
          'annual': {
            'amountMinor': 4800,
            'currency': 'CNY',
            'durationDays': 365,
          },
        },
      },
    };
    expect(
      () => PlusExternalCatalog.parse(catalog(), channel: 'android_non_play'),
      throwsFormatException,
    );
    final badTerm = catalog();
    (((badTerm['externalCheckout'] as Map)['plans'] as Map)['annual']
            as Map)['durationDays'] =
        360;
    expect(
      () => PlusExternalCatalog.parse(badTerm, channel: 'windows'),
      throwsFormatException,
    );
  });
}
