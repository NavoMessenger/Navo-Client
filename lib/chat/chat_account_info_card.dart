//
//  chat_account_info_card.dart
//
//  Official-style stranger account info card shown in the transcript.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import 'chat_view_model.dart';

/// Regional-indicator flag emoji for a 2-letter ISO country code.
String countryFlagEmoji(String isoCode) {
  final code = isoCode.trim().toUpperCase();
  if (code.length != 2) return '';
  final a = code.codeUnitAt(0);
  final b = code.codeUnitAt(1);
  if (a < 0x41 || a > 0x5A || b < 0x41 || b > 0x5A) return '';
  return String.fromCharCodes([0x1F1E6 + a - 0x41, 0x1F1E6 + b - 0x41]);
}

String _localizedCountryName(String iso) {
  final key = 'country$iso';
  final name = AppStrings.t(key);
  return name == key ? iso : name;
}

class ChatAccountInfoCard extends StatelessWidget {
  const ChatAccountInfoCard({
    super.key,
    required this.info,
    required this.displayName,
  });

  final AccountInfoData info;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final lines = <String>[];
    final name = displayName.trim();
    if (name.isNotEmpty) lines.add(name);

    if (info.hasRegistration) {
      lines.add(
        AppStrings.t(AppStringKeys.accountInfoRegistered, {
          'year': info.registrationYear,
          'month': info.registrationMonth,
        }),
      );
    }

    if (info.hasPhoneCountry) {
      final iso = info.phoneNumberCountryCode;
      final flag = countryFlagEmoji(iso);
      final country = _localizedCountryName(iso);
      final place = [if (flag.isNotEmpty) flag, country].join(' ');
      lines.add(
        AppStrings.t(AppStringKeys.accountInfoPhone, {'country': place}),
      );
    }

    lines.add(AppStrings.t(AppStringKeys.accountInfoUnofficial));

    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 8, 48, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: glassSurface(
            semantic: GlassSemantic.notice,
            enableBlur: false,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < lines.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  Text(
                    lines[i],
                    textAlign: TextAlign.center,
                    style:
                        AppTextStyle.footnote(
                          i == 0 && name.isNotEmpty
                              ? context.colors.textPrimary
                              : context.colors.textSecondary,
                          weight: i == 0 && name.isNotEmpty
                              ? AppTextWeight.semibold
                              : AppTextWeight.regular,
                        ).copyWith(
                          fontSize: i == 0 && name.isNotEmpty ? 15 : 13,
                          height: 1.25,
                        ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
