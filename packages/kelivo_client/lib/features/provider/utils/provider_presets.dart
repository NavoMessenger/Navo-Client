import '../../../core/providers/settings_provider.dart';
import '../../../l10n/app_localizations.dart';

/// Both layouts share the same provider identities and localized labels.
List<({String key, String name})> providerPresets(
  SettingsProvider settings,
  AppLocalizations l10n,
) => [
  for (final key in settings.visiblePresetKeys)
    (
      key: key,
      name: switch (key) {
        'Aliyun' => l10n.providersPageAliyunName,
        'Zhipu AI' => l10n.providersPageZhipuName,
        'SiliconFlow' => l10n.providersPageSiliconFlowName,
        'ByteDance' => l10n.providersPageByteDanceName,
        'Vercel' => 'Vercel AI Gateway',
        _ => key,
      },
    ),
];
