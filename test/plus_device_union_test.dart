import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_entitlement_store.dart';

PlusAccountGrant grant(
  String id, {
  bool active = true,
  bool lifetime = false,
  DateTime? expiresAt,
}) => PlusAccountGrant(
  telegramId: id,
  owner: 'owner-$id',
  environment: 'production',
  active: active,
  lifetime: lifetime,
  expiresAt: expiresAt,
  status: active ? PlusStatus.active : PlusStatus.free,
);

void main() {
  final now = DateTime.utc(2026, 10, 5);

  test('device union selects the latest valid subscription', () {
    final selected = selectDevicePlusGrant([
      grant('a', expiresAt: now.add(const Duration(days: 2))),
      grant('b', expiresAt: now.add(const Duration(days: 5))),
      grant('c', expiresAt: now.subtract(const Duration(seconds: 1))),
    ], now: now);
    expect(selected?.telegramId, 'b');
  });

  test('lifetime grant wins over subscriptions', () {
    final selected = selectDevicePlusGrant([
      grant('subscription', expiresAt: now.add(const Duration(days: 365))),
      grant('lifetime', lifetime: true),
    ], now: now);
    expect(selected?.telegramId, 'lifetime');
    expect(selected?.lifetime, isTrue);
  });

  test('removing the source removes its contribution from the union', () {
    final grants = {
      'paid': grant('paid', expiresAt: now.add(const Duration(days: 1))),
      'free': grant('free', active: false),
    };
    expect(selectDevicePlusGrant(grants.values, now: now), isNotNull);
    grants.remove('paid');
    expect(selectDevicePlusGrant(grants.values, now: now), isNull);
  });
}
