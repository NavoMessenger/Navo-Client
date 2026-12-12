import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_purchase_delivery.dart';

void main() {
  test('verify and deliver precede store completion', () async {
    final events = <String>[];
    final service = PlusPurchaseDelivery();
    await service.run(
      'one',
      verify: () async {
        events.add('verify');
        return {'active': true};
      },
      grant: (e) async {
        expect(e['active'], true);
        events.add('grant');
      },
      complete: () async {
        events.add('complete');
      },
    );
    expect(events, ['verify', 'grant', 'complete']);
  });
  test('verification failure never grants or finishes and can retry', () async {
    final service = PlusPurchaseDelivery();
    var grants = 0, finishes = 0;
    Future<void> attempt(bool fail) => service.run(
      'one',
      verify: () async {
        if (fail) throw StateError('offline');
        return {'active': true};
      },
      grant: (_) async {
        grants++;
      },
      complete: () async {
        finishes++;
      },
    );
    await expectLater(attempt(true), throwsStateError);
    expect(grants, 0);
    expect(finishes, 0);
    await attempt(false);
    expect(grants, 1);
    expect(finishes, 1);
  });
  test('duplicate callbacks join one in-flight verification', () async {
    final service = PlusPurchaseDelivery();
    final gate = Completer<Map<String, dynamic>>();
    var verifies = 0, finishes = 0;
    Future<void> attempt() => service.run(
      'one',
      verify: () {
        verifies++;
        return gate.future;
      },
      grant: (_) async {},
      complete: () async {
        finishes++;
      },
    );
    final a = attempt(), b = attempt();
    gate.complete({'active': true});
    await Future.wait([a, b]);
    expect(verifies, 1);
    expect(finishes, 1);
  });
  test(
    'identity change during delivery does not finish the transaction',
    () async {
      final service = PlusPurchaseDelivery();
      var finishes = 0;
      await expectLater(
        service.run(
          'one',
          verify: () async => {},
          grant: (_) async {
            throw StateError('account changed');
          },
          complete: () async {
            finishes++;
          },
        ),
        throwsStateError,
      );
      expect(finishes, 0);
    },
  );
}
