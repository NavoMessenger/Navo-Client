import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/privacy_rule_options.dart';

void main() {
  test('empty rules mean nobody (TDLib strips trailing RestrictAll)', () {
    expect(
      PrivacyRulesSnapshot.parse(const []).base,
      PrivacyVisibilityOption.nobody,
    );
    expect(privacyVisibilityFromRules(const []), PrivacyVisibilityOption.nobody);
  });

  test('AllowUsers alone is nobody with always exceptions', () {
    final snap = PrivacyRulesSnapshot.parse([
      {
        '@type': 'userPrivacySettingRuleAllowUsers',
        'user_ids': ['1', 2],
      },
    ]);
    expect(snap.base, PrivacyVisibilityOption.nobody);
    expect(snap.alwaysUserIds, {1, 2});
    expect(snap.neverUserIds, isEmpty);
    expect(snap.exceptionCount, 2);
  });

  test('decodes RestrictAll when present as nobody', () {
    expect(
      privacyVisibilityFromRules([
        {'@type': 'userPrivacySettingRuleAllowAll'},
        {'@type': 'userPrivacySettingRuleRestrictAll'},
      ]),
      PrivacyVisibilityOption.nobody,
    );
  });

  test('parses contacts with never exceptions', () {
    final snap = PrivacyRulesSnapshot.parse([
      {
        '@type': 'userPrivacySettingRuleRestrictUsers',
        'user_ids': ['2'],
      },
      {
        '@type': 'userPrivacySettingRuleRestrictChatMembers',
        'chat_ids': [99],
      },
      {'@type': 'userPrivacySettingRuleAllowContacts'},
    ]);
    expect(snap.base, PrivacyVisibilityOption.contacts);
    expect(snap.neverUserIds, {2});
    expect(snap.neverChatIds, {99});
    expect(snap.exceptionCount, 2);
  });

  test('parses everyone with never exceptions', () {
    final snap = PrivacyRulesSnapshot.parse([
      {
        '@type': 'userPrivacySettingRuleRestrictUsers',
        'user_ids': [5],
      },
      {'@type': 'userPrivacySettingRuleAllowAll'},
    ]);
    expect(snap.base, PrivacyVisibilityOption.everyone);
    expect(snap.neverUserIds, {5});
  });

  test('preserves AllowPremiumUsers on encode round-trip', () {
    final snap = PrivacyRulesSnapshot.parse([
      {
        '@type': 'userPrivacySettingRuleAllowUsers',
        'user_ids': [10],
      },
      {'@type': 'userPrivacySettingRuleAllowPremiumUsers'},
      {'@type': 'userPrivacySettingRuleAllowContacts'},
    ]);
    expect(snap.base, PrivacyVisibilityOption.contacts);
    expect(snap.alwaysUserIds, {10});
    expect(
      snap.preservedRules.map((r) => r['@type']),
      contains('userPrivacySettingRuleAllowPremiumUsers'),
    );

    final encoded = snap.encode();
    expect(
      encoded.map((r) => r['@type']),
      containsAll([
        'userPrivacySettingRuleAllowUsers',
        'userPrivacySettingRuleAllowPremiumUsers',
        'userPrivacySettingRuleAllowContacts',
      ]),
    );

    final again = PrivacyRulesSnapshot.parse(encoded);
    expect(again.base, PrivacyVisibilityOption.contacts);
    expect(again.alwaysUserIds, {10});
    expect(
      again.preservedRules.map((r) => r['@type']),
      contains('userPrivacySettingRuleAllowPremiumUsers'),
    );
  });

  test('encode round-trip preserves exceptions for contacts', () {
    const original = PrivacyRulesSnapshot(
      base: PrivacyVisibilityOption.contacts,
      alwaysUserIds: {10},
      neverUserIds: {20},
      alwaysChatIds: {30},
      neverChatIds: {40},
    );
    final encoded = original.encode();
    final parsed = PrivacyRulesSnapshot.parse(encoded);
    expect(parsed.base, original.base);
    expect(parsed.alwaysUserIds, original.alwaysUserIds);
    expect(parsed.neverUserIds, original.neverUserIds);
    expect(parsed.alwaysChatIds, original.alwaysChatIds);
    expect(parsed.neverChatIds, original.neverChatIds);
  });

  test('nobody encode then parse keeps always exceptions after RestrictAll strip', () {
    const original = PrivacyRulesSnapshot(
      base: PrivacyVisibilityOption.nobody,
      alwaysUserIds: {7},
    );
    final encoded = original.encode();
    expect(
      encoded.last['@type'],
      'userPrivacySettingRuleRestrictAll',
    );
    // Simulate TDLib stripping trailing RestrictAll on read.
    final fromServer = encoded.sublist(0, encoded.length - 1);
    final parsed = PrivacyRulesSnapshot.parse(fromServer);
    expect(parsed.base, PrivacyVisibilityOption.nobody);
    expect(parsed.alwaysUserIds, {7});
  });

  test('withBase drops inapplicable exceptions', () {
    const snap = PrivacyRulesSnapshot(
      base: PrivacyVisibilityOption.contacts,
      alwaysUserIds: {1},
      neverUserIds: {2},
      alwaysChatIds: {3},
      neverChatIds: {4},
    );
    final everyone = snap.withBase(PrivacyVisibilityOption.everyone);
    expect(everyone.alwaysUserIds, isEmpty);
    expect(everyone.alwaysChatIds, isEmpty);
    expect(everyone.neverUserIds, {2});
    expect(everyone.neverChatIds, {4});

    final nobody = snap.withBase(PrivacyVisibilityOption.nobody);
    expect(nobody.alwaysUserIds, {1});
    expect(nobody.alwaysChatIds, {3});
    expect(nobody.neverUserIds, isEmpty);
    expect(nobody.neverChatIds, isEmpty);
  });

  test('parse does not clear always exceptions via withBase', () {
    final snap = PrivacyRulesSnapshot.parse([
      {
        '@type': 'userPrivacySettingRuleAllowUsers',
        'user_ids': [42],
      },
    ]);
    expect(snap.base, PrivacyVisibilityOption.nobody);
    expect(snap.alwaysUserIds, {42});
  });

  test('formatPrivacySummary appends exception count', () {
    expect(formatPrivacySummary('不允许任何人', 0), '不允许任何人');
    expect(formatPrivacySummary('不允许任何人', 1), '不允许任何人 (+1)');
  });
}
