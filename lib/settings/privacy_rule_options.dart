import 'package:navo/l10n/app_localizations.dart';

import '../tdlib/json_helpers.dart';

enum PrivacyVisibilityOption {
  everyone,
  contacts,
  nobody;

  String get labelKey => switch (this) {
    PrivacyVisibilityOption.everyone => AppStringKeys.privacyVisibilityEveryone,
    PrivacyVisibilityOption.contacts => AppStringKeys.privacyVisibilityContacts,
    PrivacyVisibilityOption.nobody => AppStringKeys.privacyVisibilityNobody,
  };

  String get ruleType => switch (this) {
    PrivacyVisibilityOption.everyone => 'userPrivacySettingRuleAllowAll',
    PrivacyVisibilityOption.contacts => 'userPrivacySettingRuleAllowContacts',
    PrivacyVisibilityOption.nobody => 'userPrivacySettingRuleRestrictAll',
  };
}

/// Appends `(+N)` when [exceptionCount] is positive.
String formatPrivacySummary(String baseLabel, int exceptionCount) {
  if (exceptionCount <= 0) return baseLabel;
  return '$baseLabel (+$exceptionCount)';
}

bool _isBroadRule(String? type) =>
    type == 'userPrivacySettingRuleAllowAll' ||
    type == 'userPrivacySettingRuleAllowContacts' ||
    type == 'userPrivacySettingRuleRestrictAll';

bool _isUserOrChatException(String? type) =>
    type == 'userPrivacySettingRuleAllowUsers' ||
    type == 'userPrivacySettingRuleRestrictUsers' ||
    type == 'userPrivacySettingRuleAllowChatMembers' ||
    type == 'userPrivacySettingRuleRestrictChatMembers';

/// Parsed privacy rules: one broad visibility plus Always / Never exceptions.
///
/// TDLib strips a trailing `RestrictAll` when converting from MTProto, and
/// treats "no matching rule" as deny — so an empty rule list means **nobody**,
/// not everyone.
class PrivacyRulesSnapshot {
  const PrivacyRulesSnapshot({
    required this.base,
    this.alwaysUserIds = const {},
    this.neverUserIds = const {},
    this.alwaysChatIds = const {},
    this.neverChatIds = const {},
    this.preservedRules = const [],
  });

  final PrivacyVisibilityOption base;
  final Set<int> alwaysUserIds;
  final Set<int> neverUserIds;
  final Set<int> alwaysChatIds;
  final Set<int> neverChatIds;

  /// Non-broad / non user-chat rules kept for round-trip
  /// (e.g. `AllowPremiumUsers`, `AllowBots`, `RestrictBots`).
  final List<Map<String, dynamic>> preservedRules;

  int get exceptionCount =>
      alwaysUserIds.length +
      neverUserIds.length +
      alwaysChatIds.length +
      neverChatIds.length;

  bool get showAlwaysSection =>
      base == PrivacyVisibilityOption.nobody ||
      base == PrivacyVisibilityOption.contacts;

  bool get showNeverSection =>
      base == PrivacyVisibilityOption.everyone ||
      base == PrivacyVisibilityOption.contacts;

  /// Localized summary for list trailing, e.g. `不允许任何人 (+1)`.
  String summaryLabel() =>
      formatPrivacySummary(AppStrings.t(base.labelKey), exceptionCount);

  PrivacyRulesSnapshot copyWith({
    PrivacyVisibilityOption? base,
    Set<int>? alwaysUserIds,
    Set<int>? neverUserIds,
    Set<int>? alwaysChatIds,
    Set<int>? neverChatIds,
    List<Map<String, dynamic>>? preservedRules,
  }) {
    return PrivacyRulesSnapshot(
      base: base ?? this.base,
      alwaysUserIds: alwaysUserIds ?? this.alwaysUserIds,
      neverUserIds: neverUserIds ?? this.neverUserIds,
      alwaysChatIds: alwaysChatIds ?? this.alwaysChatIds,
      neverChatIds: neverChatIds ?? this.neverChatIds,
      preservedRules: preservedRules ?? this.preservedRules,
    );
  }

  /// Change base while keeping exceptions that still apply.
  PrivacyRulesSnapshot withBase(PrivacyVisibilityOption next) {
    return PrivacyRulesSnapshot(
      base: next,
      alwaysUserIds: next == PrivacyVisibilityOption.everyone
          ? const {}
          : alwaysUserIds,
      alwaysChatIds: next == PrivacyVisibilityOption.everyone
          ? const {}
          : alwaysChatIds,
      neverUserIds: next == PrivacyVisibilityOption.nobody
          ? const {}
          : neverUserIds,
      neverChatIds: next == PrivacyVisibilityOption.nobody
          ? const {}
          : neverChatIds,
      preservedRules: preservedRules,
    );
  }

  List<Map<String, dynamic>> encode() {
    final rules = <Map<String, dynamic>>[];
    if (showAlwaysSection) {
      if (alwaysUserIds.isNotEmpty) {
        rules.add({
          '@type': 'userPrivacySettingRuleAllowUsers',
          'user_ids': alwaysUserIds.toList()..sort(),
        });
      }
      if (alwaysChatIds.isNotEmpty) {
        rules.add({
          '@type': 'userPrivacySettingRuleAllowChatMembers',
          'chat_ids': alwaysChatIds.toList()..sort(),
        });
      }
    }

    // Keep premium/bots/etc. between Always and Never, matching common
    // Telegram order (e.g. AllowPremiumUsers before AllowContacts).
    for (final rule in preservedRules) {
      final type = rule.type;
      if (type == null || _isBroadRule(type) || _isUserOrChatException(type)) {
        continue;
      }
      rules.add(Map<String, dynamic>.from(rule));
    }

    if (showNeverSection) {
      if (neverUserIds.isNotEmpty) {
        rules.add({
          '@type': 'userPrivacySettingRuleRestrictUsers',
          'user_ids': neverUserIds.toList()..sort(),
        });
      }
      if (neverChatIds.isNotEmpty) {
        rules.add({
          '@type': 'userPrivacySettingRuleRestrictChatMembers',
          'chat_ids': neverChatIds.toList()..sort(),
        });
      }
    }

    // Nobody may be encoded as RestrictAll; TDLib strips it on read so an
    // empty list round-trips back to nobody via [parse].
    rules.add({'@type': base.ruleType});
    return rules;
  }

  static PrivacyRulesSnapshot parse(List<Map<String, dynamic>> rules) {
    // TDLib: "If no rule matches, the action is not allowed."
    // Trailing RestrictAll is stripped when syncing from the server.
    var base = PrivacyVisibilityOption.nobody;
    final alwaysUsers = <int>{};
    final neverUsers = <int>{};
    final alwaysChats = <int>{};
    final neverChats = <int>{};
    final preserved = <Map<String, dynamic>>[];

    for (final rule in rules) {
      switch (rule.type) {
        case 'userPrivacySettingRuleAllowAll':
          base = PrivacyVisibilityOption.everyone;
        case 'userPrivacySettingRuleAllowContacts':
          base = PrivacyVisibilityOption.contacts;
        case 'userPrivacySettingRuleRestrictAll':
          base = PrivacyVisibilityOption.nobody;
        case 'userPrivacySettingRuleAllowUsers':
          alwaysUsers.addAll(_ids(rule, 'user_ids'));
        case 'userPrivacySettingRuleRestrictUsers':
          neverUsers.addAll(_ids(rule, 'user_ids'));
        case 'userPrivacySettingRuleAllowChatMembers':
          alwaysChats.addAll(_ids(rule, 'chat_ids'));
        case 'userPrivacySettingRuleRestrictChatMembers':
          neverChats.addAll(_ids(rule, 'chat_ids'));
        default:
          if (rule.type != null) {
            preserved.add(Map<String, dynamic>.from(rule));
          }
      }
    }

    return PrivacyRulesSnapshot(
      base: base,
      alwaysUserIds: alwaysUsers,
      neverUserIds: neverUsers,
      alwaysChatIds: alwaysChats,
      neverChatIds: neverChats,
      preservedRules: preserved,
    );
  }

  static Set<int> _ids(Map<String, dynamic> rule, String key) {
    final raw = rule[key];
    if (raw is! List) return {};
    final out = <int>{};
    for (final e in raw) {
      if (e is int) {
        out.add(e);
      } else if (e is num) {
        out.add(e.toInt());
      } else if (e is String) {
        final n = int.tryParse(e);
        if (n != null) out.add(n);
      }
    }
    return out;
  }
}

PrivacyVisibilityOption privacyVisibilityFromRules(
  List<Map<String, dynamic>> rules,
) {
  return PrivacyRulesSnapshot.parse(rules).base;
}
