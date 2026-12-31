//
//  profile_info_rows.dart
//
//  Flat Telegram-style info / settings rows for peer profiles.
//

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../../chat/chat_invite.dart';
import '../../chat/telegram_rich_text.dart';
import '../../community_passport/badge_link.dart';
import '../../components/app_icons.dart';
import '../../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../../components/toast.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import 'package:navo/components/navo_glass_components.dart';

class ProfileInfoRowData {
  const ProfileInfoRowData({
    required this.title,
    this.value = '',
    this.subtitle,
    this.entities = const [],
    this.valueChild,
    this.onTap,
    this.copyable = false,
    this.copyText,
    this.onQr,
    this.aliases = const [],
    this.onOpenAlias,
    this.destructive = false,
    this.showChevron = false,
    this.accentValue = false,
    this.multiline = false,
    this.trailingSwitch,
  });

  /// Every public profile uses the first active name for share, copy and QR.
  factory ProfileInfoRowData.publicUsernames({
    required List<String> usernames,
    required ValueChanged<String> onOpen,
    VoidCallback? onQr,
  }) {
    final primary = usernames.first;
    final invite = ChatInvite.public(primary);
    return ProfileInfoRowData(
      title: AppStrings.t(AppStringKeys.chatInfoShareLink),
      value: invite.display,
      accentValue: true,
      copyable: true,
      copyText: invite.url,
      aliases: usernames.skip(1).toList(growable: false),
      onOpenAlias: onOpen,
      onQr: onQr,
      onTap: () => onOpen(invite.url),
    );
  }

  final List<String> aliases;
  final ValueChanged<String>? onOpenAlias;
  final VoidCallback? onQr;
  final String title;
  final String value;
  final String? subtitle;
  final List<MessageTextEntity> entities;
  final Widget? valueChild;
  final VoidCallback? onTap;
  final bool copyable;

  /// 复制按钮实际写入剪贴板的内容；为空时回退到 [value]。
  final String? copyText;
  final bool destructive;
  final bool showChevron;
  final bool accentValue;
  final bool multiline;

  /// When set, shows a Cupertino-style switch as trailing control.
  /// Pass `onChanged: null` to show a disabled switch (e.g. master feature off).
  final ({bool value, ValueChanged<bool>? onChanged})? trailingSwitch;
}

class ProfileInfoSection extends StatelessWidget {
  const ProfileInfoSection({super.key, required this.rows});

  final List<ProfileInfoRowData> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: glassSurface(
        semantic: GlassSemantic.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              ProfileInfoRow(data: rows[i]),
              if (i != rows.length - 1)
                Divider(
                  height: AppMetric.divider,
                  thickness: AppMetric.divider,
                  indent: 16,
                  color: c.divider,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class ProfileInfoRow extends StatelessWidget {
  const ProfileInfoRow({super.key, required this.data});

  final ProfileInfoRowData data;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final switchDisabled =
        data.trailingSwitch != null && data.trailingSwitch!.onChanged == null;
    final titleColor = data.destructive
        ? context.colors.danger
        : (switchDisabled ? c.textTertiary : context.colors.action);
    final valueColor = data.destructive
        ? context.colors.danger
        : (data.accentValue ? context.colors.action : c.textPrimary);

    Future<void> copy([String? url]) async {
      final copySource = (url ?? data.copyText ?? data.value).trim();
      final text = copySource.isNotEmpty ? copySource : data.title;
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        showToast(context, AppStringKeys.topicPostContentCopied);
      }
    }

    Widget valueWidget;
    if (data.valueChild != null) {
      valueWidget = data.valueChild!;
    } else if (data.value.isNotEmpty &&
        (data.entities.isNotEmpty || data.multiline)) {
      valueWidget = TelegramRichText(
        text: data.value,
        entities: data.entities,
        style: AppTextStyle.bodyLarge(valueColor).copyWith(height: 1.25),
      );
    } else if (data.value.isNotEmpty) {
      valueWidget = Text(
        data.value,
        maxLines: data.onOpenAlias != null ? null : 2,
        overflow: data.onOpenAlias == null
            ? TextOverflow.ellipsis
            : TextOverflow.clip,
        style: AppTextStyle.bodyLarge(valueColor).copyWith(height: 1.25),
      );
    } else {
      valueWidget = const SizedBox.shrink();
    }

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        crossAxisAlignment: data.multiline
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(data.title, style: AppTextStyle.footnote(titleColor)),
                if (data.value.isNotEmpty || data.valueChild != null) ...[
                  const SizedBox(height: 4),
                  valueWidget,
                ],
                if (data.aliases.isNotEmpty)
                  Wrap(
                    spacing: 10,
                    children: [
                      for (final alias in data.aliases)
                        DesktopClickable(
                          onTap: () => data.onOpenAlias?.call(
                            ChatInvite.public(alias).url,
                          ),
                          onLongPress: () => copy(ChatInvite.public(alias).url),
                          onSecondaryTap: () =>
                              copy(ChatInvite.public(alias).url),
                          borderRadius: BorderRadius.circular(AppRadius.small),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              '@$alias',
                              style: AppTextStyle.footnote(
                                context.colors.action,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                if (data.subtitle != null && data.subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    data.subtitle!,
                    style: AppTextStyle.footnote(c.textTertiary),
                  ),
                ],
              ],
            ),
          ),
          if (data.trailingSwitch != null) ...[
            const SizedBox(width: 8),
            NavoGlassSwitch(
              value: data.trailingSwitch!.value,
              onChanged: data.trailingSwitch!.onChanged,
            ),
          ],
          if (data.onQr != null) ...[
            const SizedBox(width: 8),
            DesktopClickable(
              tooltip: AppStrings.t(AppStringKeys.peerProfileActionQr),
              onTap: data.onQr,
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AppIcon(
                  HeroAppIcons.qrcode,
                  size: 18,
                  color: c.textTertiary,
                ),
              ),
            ),
          ],
          if (data.copyable) ...[
            const SizedBox(width: 8),
            DesktopClickable(
              onTap: copy,
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AppIcon(
                  HeroAppIcons.copy,
                  size: 18,
                  color: c.textTertiary,
                ),
              ),
            ),
          ],
          if (data.showChevron) ...[
            const SizedBox(width: 4),
            AppIcon(
              HeroAppIcons.next(context),
              size: 16,
              color: c.textTertiary,
            ),
          ],
        ],
      ),
    );

    if (data.onTap == null && !data.copyable) return content;
    return DesktopClickable.row(
      onTap: data.onTap ?? (data.copyable ? copy : null),
      child: content,
    );
  }
}

/// Scan plain text for http(s) URLs and @usernames to build temporary entities.
List<MessageTextEntity> scanPlainTextEntities(String text) {
  if (text.isEmpty) return const [];
  final result = <MessageTextEntity>[];
  final url = RegExp(r'https?://[^\s<>\]]+', caseSensitive: false);
  for (final m in url.allMatches(text)) {
    result.add(
      MessageTextEntity(
        type: 'textEntityTypeUrl',
        offset: m.start,
        length: m.end - m.start,
      ),
    );
  }
  final mention = RegExp(r'(?<![\w@])@([A-Za-z0-9_]{3,32})(?![\w@])');
  for (final m in mention.allMatches(text)) {
    result.add(
      MessageTextEntity(
        type: 'textEntityTypeMention',
        offset: m.start,
        length: m.end - m.start,
      ),
    );
  }
  result.sort((a, b) => a.offset.compareTo(b.offset));
  return result;
}

/// Short signatures may omit https://, and Telegram can omit just the link
/// entity while still returning mentions and other formatted spans.
List<MessageTextEntity> profileBioEntities(
  String text,
  List<MessageTextEntity> supplied,
) {
  final entities = supplied.isEmpty ? scanPlainTextEntities(text) : supplied;
  final extra = <MessageTextEntity>[];
  for (final m in BadgeLink.matches(text)) {
    if (entities.any((e) => e.offset < m.end && e.end > m.start)) continue;
    extra.add(
      MessageTextEntity(
        type: 'textEntityTypeUrl',
        offset: m.start,
        length: m.end - m.start,
      ),
    );
  }
  if (extra.isEmpty) return entities;
  return [...entities, ...extra]..sort((a, b) => a.offset.compareTo(b.offset));
}
