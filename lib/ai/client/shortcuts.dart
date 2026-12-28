import 'package:Kelivo/main.dart' show ClientPage, KelivoPane;
import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/navo_glass_components.dart';
import '../../components/ui_components.dart' show NavigationRow;
import '../../l10n/app_localizations.dart';

class AiClientStarter extends StatelessWidget {
  const AiClientStarter({
    super.key,
    this.seed,
    required this.insert,
    required this.returnDraft,
    required this.paused,
    required this.budget,
  });
  final String? seed;
  final ValueChanged<String> insert;
  final bool returnDraft, paused;
  final VoidCallback budget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tasks = [
      if (returnDraft) ('Reply', Icons.reply_rounded),
      ('Rewrite', Icons.edit_outlined),
      ('Summary', Icons.short_text_rounded),
      if (!returnDraft) ('Translate', Icons.translate_rounded),
    ];
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
            ),
            width: 60,
            height: 60,
            child: Icon(
              HeroAppIcons.wandMagicSparkles.data,
              size: 28,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            AppStrings.t('aiClientHello'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            AppStrings.t('aiClientLocal'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              if (seed != null)
                ActionChip(
                  avatar: const Icon(Icons.note_add_outlined),
                  label: Text(
                    AppStrings.currentLocaleKey.startsWith('zh')
                        ? '插入选中文字'
                        : 'Insert selected text',
                  ),
                  onPressed: () => insert(seed!),
                ),
              for (final (name, icon) in tasks)
                ActionChip(
                  key: ValueKey('ai-starter-' + name),
                  avatar: Icon(icon, size: 17, color: colors.primary),
                  visualDensity: VisualDensity.standard,
                  label: Text(AppStrings.t('aiClient' + name)),
                  side: BorderSide(
                    color: colors.primary.withValues(alpha: .20),
                  ),
                  backgroundColor: colors.primary.withValues(alpha: .045),
                  shape: const StadiumBorder(),
                  onPressed: () => name == 'Translate'
                      ? KelivoPane.open(ClientPage.translate)
                      : insert(AppStrings.t('aiClient' + name + 'Text')),
                ),
            ],
          ),
          if (paused)
            TextButton.icon(
              icon: const Icon(Icons.pause_circle_outline_rounded, size: 18),
              label: Text(AppStrings.t('aiClientResumeHint')),
              onPressed: budget,
            ),
        ],
      ),
    );
  }
}

enum ChatShortcut {
  history,
  records,
  translate,
  map,
  temporary,
  budget,
  settings,
}

class AiClientShortcuts extends StatelessWidget {
  const AiClientShortcuts({
    super.key,
    required this.paused,
    required this.count,
    required this.history,
    required this.map,
    this.temporary,
  });
  final bool paused;
  final int count;
  final String history;
  final String? map, temporary;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget entry(
      ChatShortcut action,
      IconData icon,
      String text, {
      Widget? detail,
    }) => NavigationRow(
      leading: Icon(
        icon,
        color: action == ChatShortcut.budget && paused
            ? colors.error
            : colors.primary,
      ),
      title: Text(text, key: ValueKey('ai-shortcut-${action.name}')),
      trailing: detail,
      onTap: () => Navigator.pop(context, action),
    );
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: NavoGlassSection(
          children: [
            entry(ChatShortcut.history, HeroAppIcons.clock.data, history),
            entry(
              ChatShortcut.records,
              Icons.forum_outlined,
              AppStrings.currentLocaleKey.startsWith('zh')
                  ? 'Telegram 记录'
                  : 'Telegram records',
            ),
            entry(
              ChatShortcut.translate,
              Icons.translate_rounded,
              AppStrings.t('aiClientTranslate'),
            ),
            if (temporary != null)
              entry(
                ChatShortcut.temporary,
                Icons.chat_bubble_outline_rounded,
                temporary!,
              ),
            if (map != null) entry(ChatShortcut.map, Icons.map_outlined, map!),
            entry(
              ChatShortcut.budget,
              paused ? Icons.pause_circle_outline_rounded : Icons.speed_rounded,
              AppStrings.t('aiClientBudget'),
              detail: Text(
                count.toString(),
                style: TextStyle(
                  color: paused ? colors.error : colors.onSurfaceVariant,
                ),
              ),
            ),
            entry(
              ChatShortcut.settings,
              HeroAppIcons.gear.data,
              AppStrings.t(AppStringKeys.profileSettings),
            ),
          ],
        ),
      ),
    );
  }
}
