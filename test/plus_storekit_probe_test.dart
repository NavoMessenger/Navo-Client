import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase_storekit/store_kit_wrappers.dart';
import 'package:navo/plus/plus_storekit_probe.dart';

void main() {
  test(
    'probe coalesces concurrent and repeated queries for one product',
    () async {
      var calls = 0;
      final pending = Completer<SkProductResponseWrapper>();
      final probe = PlusStoreKitProbe(
        query: (ids) {
          calls++;
          expect(ids, ['im.navo.app.plus']);
          return pending.future;
        },
      );
      final first = probe.once('im.navo.app.plus');
      final second = probe.once('im.navo.app.plus');
      pending.complete(
        SkProductResponseWrapper(
          products: [],
          invalidProductIdentifiers: ['im.navo.app.plus'],
        ),
      );
      expect(await first, 'sk1 matched=false invalid=true count=0');
      expect(await second, await first);
      expect(await probe.once('im.navo.app.plus'), await first);
      expect(calls, 1);
    },
  );

  test('probe does not expose native account messages or details', () async {
    final probe = PlusStoreKitProbe(
      query: (_) async {
        throw PlatformException(
          code: 'request_failed',
          message: 'private account',
          details: {'token': 'private'},
        );
      },
    );
    expect(await probe.once('im.navo.app.plus'), 'sk1 error=request_failed');
  });
}
