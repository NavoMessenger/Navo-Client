//
//  ui_components.dart
//
//  Reusable reference-styled building blocks. People use circular avatars;
//  groups use rounded squares. Bubbles have a small tail. Port of the Swift
//  `UIComponents` (NavHeader, badges, dividers, separators, bubble shape).
//

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:provider/provider.dart';

import '../chat/custom_emoji.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import 'app_icons.dart';
import 'navo_glass_components.dart';
import 'desktop.dart';
import 'page_layout.dart';
import 'package:navo/theme/glass_surface_style.dart';

/// Flat reference-style header bar: optional back chevron, leading title,
/// optional trailing icon.
///
/// When [onBack] is null and [automaticallyImplyBack] is true, a back control
/// is shown if the nearest [Navigator] can pop. That keeps back on small-screen
/// push stacks while hiding it for split-pane detail roots (cannot pop).
class NavHeader extends StatelessWidget {
  const NavHeader({
    super.key,
    required this.title,
    this.onBack,
    this.automaticallyImplyBack = true,
    this.rootTitle = false,
    this.leading,
    this.trailingIcon,
    this.onTrailing,
    this.trailing,
  });

  final String title;
  final VoidCallback? onBack;

  /// When true (default), imply a back button via [Navigator.maybePop] if
  /// [onBack] is null and the route can pop. Set false to force-hide (e.g.
  /// chat-list proxy in a split detail pane).
  final bool automaticallyImplyBack;
  final bool rootTitle;
  final Widget? leading;
  final IconData? trailingIcon;
  final VoidCallback? onTrailing;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final metrics = context.watch<ThemeController>();
    final headerHeight = isSplitChrome(context)
        ? AppMetric.splitPaneHeaderHeight
        : metrics.navHeaderHeight;
    final backAction =
        onBack ??
        (automaticallyImplyBack && Navigator.of(context).canPop()
            ? () => Navigator.of(context).maybePop()
            : null);
    final headerLeading = backAction == null
        ? leading
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              glassIconButton(
                icon: HeroAppIcons.back(context),
                onTap: backAction,
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              ),
              if (leading != null) ...[
                const SizedBox(width: AppSpacing.lg),
                leading!,
              ],
            ],
          );
    return NavoPageHeader(
      height: headerHeight,
      leading: headerLeading,
      title: Text(
        title.l10n(context),
        style: rootTitle && backAction == null
            ? AppTextStyle.pageTitle(context)
            : null,
      ),
      trailing:
          trailing ??
          (trailingIcon == null
              ? null
              : glassIconButton(
                  materialIcon: trailingIcon!,
                  onTap: onTrailing ?? () {},
                )),
    );
  }
}

/// 独立玻璃圆钮：使用包原生 [glass.GlassIconButton]，保留项目自定义的
/// `AppIconData`、激活态与长按/tooltip 兼容入口。
Widget glassIconButton({
  AppIconData? icon,
  IconData? materialIcon,
  required VoidCallback onTap,
  VoidCallback? onLongPress,
  String? tooltip,
  bool active = false,
  double size = 36,
  double iconSize = 18,
}) {
  assert(icon != null || materialIcon != null);
  Widget glyph(Color? color) => icon != null
      ? AppIcon(icon, size: iconSize, color: color)
      : Icon(materialIcon, size: iconSize, color: color);
  final iconWidget = active
      ? Builder(builder: (context) => glyph(context.colors.action))
      : glyph(null);

  final button = NavoGlassIconButton(
    icon: iconWidget,
    onPressed: onTap,
    size: size,
  );

  Widget result = button;
  if (onLongPress != null) {
    result = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress,
      child: button,
    );
  }
  if (tooltip != null && tooltip.isNotEmpty) {
    result = Tooltip(message: tooltip, child: result);
  }
  return result;
}

/// Unread-count pill. Muted/archived chats use the neutral gray variant.
///
/// [onClear] is retained for source compatibility. Badges are intentionally
/// non-interactive; clearing unread state belongs to the chat action surface.
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({
    super.key,
    required this.count,
    this.muted = false,
    this.onClear,
    this.mention = false,
    this.reaction = false,
  });
  final int count;
  final bool muted;
  final VoidCallback? onClear;

  /// Official-style `@` badge for unread mentions / replies-to-me.
  final bool mention;

  /// Official-style heart badge for unread reactions on my messages.
  final bool reaction;

  Color _color(BuildContext context) => muted && !mention && !reaction
      ? context.colors.textTertiary
      : context.colors.action;

  @override
  Widget build(BuildContext context) => MotionCue(
    kind: mention || reaction ? MotionKind.pop : MotionKind.counter,
    event: (count, mention, reaction),
    child: _body(context),
  );
  Widget _body(BuildContext context) {
    if (!mention && !reaction && count <= 0) return const SizedBox.shrink();
    if (mention && count <= 0) return const SizedBox.shrink();
    if (reaction && count <= 0) return const SizedBox.shrink();
    final color = _color(context);
    final overflowMode = context
        .watch<ThemeController>()
        .unreadBadgeOverflowMode;
    final label = mention
        ? '@'
        : reaction
        ? null
        : overflowMode.format(count);
    return Semantics(
      label: mention
          ? '@'
          : reaction
          ? 'reactions'
          : '$count',
      child: ExcludeSemantics(
        child: _UnreadBadgeBody(
          label: label,
          color: color,
          muted: muted,
          icon: reaction ? HeroAppIcons.heart : null,
        ),
      ),
    );
  }
}

class _UnreadBadgeBody extends StatelessWidget {
  const _UnreadBadgeBody({
    required this.label,
    required this.color,
    required this.muted,
    this.icon,
  });

  final String? label;
  final Color color;
  final bool muted;
  final AppIconData? icon;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    final labelText = label;
    final onBadge = muted ? readableForeground(color) : context.colors.onAction;
    // Fixed height so Row/menu cross-axis constraints cannot stretch the
    // badge into a tall capsule (Container+alignment expands otherwise).
    return Container(
      height: AppMetric.unreadBadgeMin,
      constraints: const BoxConstraints(minWidth: AppMetric.unreadBadgeMin),
      padding: EdgeInsets.symmetric(
        horizontal: (labelText != null && labelText.length > 1)
            ? AppSpacing.xs + 1
            : 0,
      ),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppMetric.unreadBadgeMin / 2),
        border: Border.all(
          color: Colors.white.withValues(alpha: muted ? 0.20 : 0.34),
          width: AppMetric.divider,
        ),
      ),
      child: icon != null
          ? AppIcon(icon, size: 13, color: onBadge)
          : Text(
              labelText ?? '',
              style: AppTextStyle.caption(
                onBadge,
                weight: AppTextWeight.semibold,
              ),
            ),
    );
  }
}

/// Compact, neutral role label with a restrained semantic tint.
class RoleTag extends StatelessWidget {
  const RoleTag({super.key, required this.role, this.title});
  final MemberRole role;
  final String? title;

  Color _color(AppColors colors) => switch (role) {
    MemberRole.owner => colors.warning,
    MemberRole.admin => colors.action,
    MemberRole.member => colors.textSecondary,
  };

  String get _label {
    if (title != null && title!.isNotEmpty) return title!;
    return switch (role) {
      MemberRole.owner => AppStrings.t(AppStringKeys.commonUiGroupOwner),
      MemberRole.admin => AppStrings.t(AppStringKeys.groupManagementLogAdmin),
      MemberRole.member => AppStrings.t(AppStringKeys.groupManagementMembers),
    };
  }

  @override
  Widget build(BuildContext context) {
    final color = _color(context.colors);
    final hasCustomTitle = title != null && title!.isNotEmpty;
    final label = hasCustomTitle ? title! : _label.l10n(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(
          color: color.withValues(alpha: 0.24),
          width: AppMetric.divider,
        ),
      ),
      child: Text(
        label,
        style: AppTextStyle.tiny(color, weight: AppTextWeight.semibold),
      ),
    );
  }
}

/// Small solid dot (muted unread indicator / tab markers).
class RedDot extends StatelessWidget {
  const RedDot({super.key, this.size = 9, this.muted = false});
  final double size;
  final bool muted;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: muted ? context.colors.textTertiary : context.colors.action,
      shape: BoxShape.circle,
    ),
  );
}

/// Thin inset list divider.
class InsetDivider extends StatelessWidget {
  const InsetDivider({super.key, this.leadingInset = 76});
  final double leadingInset;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(start: leadingInset),
    child: Container(height: AppMetric.divider, color: context.colors.divider),
  );
}

/// Standard grouped settings card. Use this for left-label/right-value rows
/// instead of duplicating per-screen private `_settingsCard` variants.
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.children,
    this.margin,
    this.padding = const EdgeInsets.all(16),
  });

  /// Grouped rows already own their horizontal insets. This avoids applying
  /// a second 16px inset around navigation rows, switches and separators.
  const SettingsCard.rows({super.key, required this.children, this.margin})
    : padding = const EdgeInsets.symmetric(vertical: AppSpacing.xs);

  final List<Widget> children;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    // ListTile / SwitchListTile ink paints on the nearest Material. Without a
    // Material *inside* FrostedCard's DecoratedBox, the card fill hides splashes
    // and triggers Flutter's "background color or ink splashes may be invisible"
    // assertion.
    final card = glassCard(
      enableBlur: false,
      showShadow: false,
      padding: padding,
      child: Material(
        type: MaterialType.transparency,
        child: ListTileTheme.merge(
          shape: DesktopRowStyle.shape,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
    return margin == null ? card : Padding(padding: margin!, child: card);
  }
}

/// A full-width row that opens another page or detail surface.
///
/// The row owns the disclosure affordance so callers cannot accidentally
/// shrink the clickable area or leave the chevron beside the label. Use
/// [trailing] for a value/badge shown immediately before the chevron.
class NavigationRow extends StatelessWidget {
  const NavigationRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.enabled = true,
    this.showChevron = true,
    this.minHeight = AppMetric.settingsRowHeight,
    this.padding = const EdgeInsetsDirectional.only(
      start: AppMetric.settingsLeadingInset,
      end: AppMetric.settingsTrailingInset,
      top: 8,
      bottom: 8,
    ),
    this.gap = 12,
    this.hoverColor,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool enabled;
  final bool showChevron;
  final double minHeight;
  final EdgeInsetsGeometry padding;
  final double gap;
  final Color? hoverColor;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final textDirection = Directionality.of(context);
    final chevron = textDirection == TextDirection.rtl
        ? HeroAppIcons.chevronLeft
        : HeroAppIcons.chevronRight;

    final labels = subtitle == null
        ? title
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [title, const SizedBox(height: 2), subtitle!],
          );

    return DesktopClickable.row(
      onTap: onTap,
      onLongPress: onLongPress,
      enabled: enabled,
      hoverColor: hoverColor,
      child: SizedBox(
        width: double.infinity,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: padding,
            child: Row(
              children: [
                if (leading != null) ...[leading!, SizedBox(width: gap)],
                Expanded(child: labels),
                if (trailing != null) ...[
                  SizedBox(width: gap),
                  Flexible(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: trailing,
                    ),
                  ),
                ],
                if (showChevron) ...[
                  const SizedBox(width: 8),
                  AppIcon(
                    chevron,
                    key: const ValueKey('navigation-row-chevron'),
                    size: AppIconSize.chevron,
                    color: enabled
                        ? c.textTertiary
                        : c.textTertiary.withValues(alpha: 0.45),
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

class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.value = '',
    this.leading,
    this.onTap,
    this.showChevron = true,
    this.height = AppMetric.settingsRowHeight,
    this.leadingInset = AppMetric.settingsLeadingInset,
    this.trailing,
  });

  final String title;
  final String value;
  final Widget? leading;
  final VoidCallback? onTap;
  final bool showChevron;
  final double height;
  final double leadingInset;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return NavigationRow(
      onTap: onTap,
      minHeight: height,
      padding: EdgeInsetsDirectional.only(
        start: leadingInset,
        end: AppMetric.settingsTrailingInset,
        top: 8,
        bottom: 8,
      ),
      leading: leading,
      title: Text(title.l10n(context), style: AppTextStyle.body(c.textPrimary)),
      trailing:
          trailing ??
          (value.isEmpty
              ? null
              : Text(
                  value.l10n(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: AppTextStyle.footnote(c.textSecondary),
                )),
      showChevron: showChevron,
    );
  }
}

class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.leading,
    this.height = AppMetric.settingsRowHeight,
    this.leadingInset = AppMetric.settingsLeadingInset,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget? leading;
  final double height;
  final double leadingInset;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      toggled: value,
      label: title.l10n(context),
      onTap: () => onChanged(!value),
      child: ExcludeSemantics(
        child: DesktopClickable.row(
          onTap: () => onChanged(!value),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: leadingInset,
                end: AppMetric.settingsTrailingInset,
                top: 8,
                bottom: 8,
              ),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 12)],
                  Expanded(
                    child: Text(
                      title.l10n(context),
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ExcludeFocus(
                    child: IgnorePointer(
                      child: NavoGlassSwitch(
                        value: value,
                        onChanged: onChanged,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Local calendar date between consecutive days in a conversation.
class DateSeparator extends StatelessWidget {
  const DateSeparator({super.key, required this.unix});
  final int unix;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: glassNoticeColor(context),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Text(
            DateText.separatorLabel(unix),
            style: AppTextStyle.caption(context.colors.textPrimary),
          ),
        ),
      ),
    ),
  );
}

/// Centered system/service banner (joins, pins, friendship notes).
class SystemBanner extends StatelessWidget {
  const SystemBanner({super.key, required this.text, this.onLongPress});
  final String text;

  /// Long-press / right-click — same entry as message bubbles (reactions + menu).
  final void Function(Rect? bounds)? onLongPress;

  void _emitLongPress(BuildContext context, [Offset? desktopAnchor]) {
    final callback = onLongPress;
    if (callback == null) return;
    Rect? bounds = desktopAnchor == null
        ? null
        : Rect.fromLTWH(desktopAnchor.dx, desktopAnchor.dy, 0, 0);
    if (bounds == null) {
      final box = context.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        bounds = box.localToGlobal(Offset.zero) & box.size;
      }
    }
    callback(bounds);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress == null ? null : () => _emitLongPress(context),
      onSecondaryTapDown: onLongPress == null
          ? null
          : (details) => _emitLongPress(context, details.globalPosition),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Center(
          child: Container(
            constraints: const BoxConstraints(
              maxWidth: AppMetric.maxBannerWidth,
            ),
            padding: AppInsets.pill,
            decoration: BoxDecoration(
              color: c.textPrimary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: AppTextStyle.caption(c.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

/// Chat-list preview: optional gray sender prefix + message, with a few "alert"
/// tags colored red.
class ChatPreviewText extends StatelessWidget {
  const ChatPreviewText({
    super.key,
    this.sender,
    required this.message,
    this.source,
    this.draft = false,
  });
  final String? sender;
  final String message;
  final ChatMessage? source;
  final bool draft; // render a red "[草稿]" prefix and ignore sender

  static const _redTags = [
    AppStringKeys.commonUiNewFileBadge,
    AppStringKeys.commonUiMentionedBySomeoneBadge,
    AppStringKeys.commonUiDraftBadge,
    AppStringKeys.commonUiMentionMeBadge,
    AppStringKeys.commonUiUnreadReactionBadge,
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isRed = _redTags.any(message.startsWith);
    final baseStyle = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: AppMotion.desktop(context)
            ? AppTextSize.footnote
            : AppTextSize.callout,
      ),
    );
    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: baseStyle,
        children: [
          if (draft)
            TextSpan(
              text: '${AppStringKeys.commonUiDraftBadge.l10n(context)} ',
              style: TextStyle(color: c.danger),
            )
          else if (sender != null && sender!.isNotEmpty)
            TextSpan(
              text: '$sender: ',
              style: TextStyle(color: c.textSecondary),
            ),
          messagePreviewSpan(
            _previewMessage(context),
            source: draft ? null : source,
            style: baseStyle.copyWith(
              color: !draft && isRed ? c.danger : c.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  String _previewMessage(BuildContext context) {
    var text = message.replaceAll('\n', ' ');
    for (final tag in _redTags) {
      if (!text.startsWith(tag)) continue;
      text = text.replaceFirst(tag, tag.l10n(context));
      break;
    }
    return text;
  }
}

/// Passive one-line previews must not steal taps, start playback or reveal a
/// spoiler. Apply offsets only to matching source text, after any badge prefix.
TextSpan messagePreviewSpan(
  String display, {
  required TextStyle style,
  ChatMessage? source,
}) {
  final plain = TextSpan(text: display, style: style);
  if (source == null || source.textEntities.isEmpty || display.isEmpty) {
    return plain;
  }
  final text = source.text.replaceAll('\n', ' ');
  if (text.isEmpty || !display.endsWith(text)) return plain;
  final entities = source.textEntities
      .where(
        (e) =>
            (e.type == 'textEntityTypeSpoiler' || e.isCustomEmoji) &&
            e.offset >= 0 &&
            e.length > 0 &&
            e.end <= text.length,
      )
      .toList();
  if (entities.isEmpty) return plain;
  // Nested custom emoji can precede their spoiler in the wire event.
  entities.sort((a, b) {
    if (a.offset != b.offset) return a.offset.compareTo(b.offset);
    if (a.isCustomEmoji != b.isCustomEmoji) return a.isCustomEmoji ? 1 : -1;
    return b.end.compareTo(a.end);
  });
  final spans = <InlineSpan>[];
  final start = display.length - text.length;
  var cursor = 0;
  var emojis = 0;
  for (final entity in entities) {
    final spoiler = entity.type == 'textEntityTypeSpoiler';
    final id = entity.customEmojiId;
    if (!spoiler && (id == null || emojis >= 32)) continue;
    final offset = start + entity.offset;
    final end = start + entity.end;
    if (offset < cursor || end > display.length || end <= offset) continue;
    if (cursor < offset) {
      spans.add(TextSpan(text: display.substring(cursor, offset)));
    }
    if (spoiler) {
      spans.add(const TextSpan(text: '••••'));
    } else {
      emojis++;
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: CustomEmojiView(
            id: id!,
            size: (style.fontSize ?? 14) * 1.24,
            static: true,
            active: false,
            color: style.color,
          ),
        ),
      );
    }
    cursor = end;
  }
  if (spans.isEmpty) return plain;
  if (cursor < display.length) {
    spans.add(TextSpan(text: display.substring(cursor)));
  }
  return TextSpan(style: style, children: spans);
}
