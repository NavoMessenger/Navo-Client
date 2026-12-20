//
//  modern_ui.dart
//
//  Shared Navo UI primitives — iMessage / system-native: search pills, empty
//  states, section headers, buttons, hoverable rows, and skeletons.
//

import 'display_image.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import 'app_icons.dart';
import 'desktop.dart';
import 'navo_glass_components.dart';
import 'page_layout.dart';
import 'search_field.dart';

/// Tappable search field chrome used on list headers.
class SearchPill extends StatelessWidget {
  const SearchPill({
    super.key,
    required this.placeholder,
    this.onTap,
    this.filled = false,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onClear,
    this.autofocus = false,
    this.trailing,
  });

  final String placeholder;
  final VoidCallback? onTap;
  final bool filled;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;
  final bool autofocus;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final source = controller;
    if (source == null) return _buildField(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: source,
      builder: (context, _, _) => _buildField(context),
    );
  }

  Widget _buildField(BuildContext context) {
    final field = filled
        ? NavoSearchField(
            placeholder: placeholder.l10n(context),
            controller: controller,
            focusNode: focusNode,
            autofocus: autofocus,
            autocorrect: true,
            textInputAction: TextInputAction.done,
            onChanged: onChanged,
            onClear: onClear,
            showClearButton: onClear != null,
            trailing: trailing,
          )
        : NavoSearchSurface(
            onClear: onClear != null && (controller?.text.isNotEmpty ?? false)
                ? onClear
                : null,
            trailing: trailing,
            editor: Text(
              placeholder.l10n(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.body(glassFieldHintColor(context)),
            ),
          );

    if (onTap == null || filled) return field;
    return Semantics(
      button: true,
      label: placeholder.l10n(context),
      child: DesktopClickable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: field,
      ),
    );
  }
}

/// Consistent search-page chrome; feature code supplies the field, optional
/// navigation action and tabs without duplicating safe-area or row geometry.
class SearchToolbar extends StatelessWidget {
  const SearchToolbar({
    super.key,
    required this.field,
    this.onBack,
    this.trailing,
    this.bottom,
    this.includeTopInset = true,
  });
  final Widget field;
  final VoidCallback? onBack;
  final Widget? trailing, bottom;
  final bool includeTopInset;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NavoPageToolbar(
        height: AppMetric.navHeaderHeight,
        includeTopInset: includeTopInset,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: NavoActionRow(
            children: [
              if (onBack != null) ...[
                NavoGlassIconButton(
                  onPressed: onBack,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: AppIcon(HeroAppIcons.back(context), size: 20),
                ),
                const SizedBox(width: AppSpacing.md),
              ],
              Expanded(child: field),
              if (trailing != null) ...[
                const SizedBox(width: AppSpacing.md),
                trailing!,
              ],
            ],
          ),
        ),
      ),
      ?bottom,
    ],
  );
}

/// Centered empty / error / loading placeholder (no mascot).
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    @Deprecated('Mascot removed in Navo; ignored') this.mascot = false,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });

  final String title;
  final String? subtitle;
  final AppIconData? icon;
  final bool mascot;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: SingleChildScrollView(
        primary: false,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.section),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Container(
                    width: compact ? 52 : 68,
                    height: compact ? 52 : 68,
                    decoration: BoxDecoration(
                      color: context.colors.selectionFill,
                      borderRadius: BorderRadius.circular(
                        compact ? AppRadius.card : AppRadius.sheet,
                      ),
                    ),
                    child: Center(
                      child: AppIcon(
                        icon!,
                        size: compact ? 26 : 32,
                        color: context.colors.action,
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? AppSpacing.lg : AppSpacing.xxl),
                ],
                Text(
                  title.l10n(context),
                  textAlign: TextAlign.center,
                  style: AppTextStyle.bodyLarge(
                    c.textPrimary,
                    weight: AppTextWeight.medium,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    subtitle!.l10n(context),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.callout(
                      c.textSecondary,
                    ).copyWith(height: 1.5),
                  ),
                ],
                if (actionLabel != null && onAction != null) ...[
                  const SizedBox(height: AppSpacing.section),
                  PrimaryButton(label: actionLabel!, onPressed: onAction!),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.xxl,
      AppSpacing.xl,
      AppSpacing.xxl,
      AppSpacing.sm,
    ),
  });

  final String title;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return NavoSectionLabel(title: Text(title.l10n(context)), padding: padding);
  }
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.expanded = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onPressed;
  final bool expanded;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return NavoGlassButton(
      label: label.l10n(context),
      onPressed: onPressed,
      enabled: enabled,
      prominent: true,
      height: AppMetric.primaryButtonHeight,
      width: expanded ? double.infinity : null,
      child: Text(
        label.l10n(context),
        style: const TextStyle(
          fontSize: AppTextSize.body,
          fontWeight: AppTextWeight.semibold,
        ),
      ),
    );
  }
}

class GhostButton extends StatelessWidget {
  const GhostButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.expanded = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    return NavoGlassButton(
      label: label.l10n(context),
      onPressed: onPressed,
      height: AppMetric.primaryButtonHeight,
      width: expanded ? double.infinity : null,
      child: Text(
        label.l10n(context),
        style: const TextStyle(
          fontSize: AppTextSize.body,
          fontWeight: AppTextWeight.medium,
        ),
      ),
    );
  }
}

class Hoverable extends StatelessWidget {
  const Hoverable({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTap,
    this.borderRadius,
    this.selected = false,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final BorderRadius? borderRadius;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? BorderRadius.circular(AppRadius.control);
    return DesktopClickable(
      onTap: onTap,
      onSecondaryTap: onSecondaryTap,
      enabled: enabled,
      borderRadius: radius,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppDuration.fast),
        decoration: BoxDecoration(
          color: selected ? context.colors.selectionFill : null,
          border: selected
              ? Border.all(
                  color: context.colors.action.withValues(alpha: .22),
                  width: AppMetric.divider,
                )
              : null,
          borderRadius: radius,
        ),
        child: child,
      ),
    );
  }
}

class PlaceholderBar extends StatelessWidget {
  const PlaceholderBar({
    super.key,
    this.width,
    required this.height,
    this.color,
  });

  final double? width;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color ?? context.colors.searchFill,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    );
  }
}

class ChatRowSkeleton extends StatelessWidget {
  const ChatRowSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: AppMetric.listRowHeight,
      child: Padding(
        padding: AppInsets.row,
        child: Row(
          children: [
            Container(
              width: AppMetric.avatarSize,
              height: AppMetric.avatarSize,
              decoration: BoxDecoration(
                color: c.searchFill,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: AppSpacing.lg),
            const Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FractionallySizedBox(
                    widthFactor: 0.34,
                    child: PlaceholderBar(height: 16),
                  ),
                  SizedBox(height: AppSpacing.md),
                  FractionallySizedBox(
                    widthFactor: 0.68,
                    child: PlaceholderBar(height: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.lg),
            const PlaceholderBar(width: 44, height: 12),
          ],
        ),
      ),
    );
  }
}

List<BoxShadow> appElevation(BuildContext context) {
  return [
    BoxShadow(
      color: context.colors.elevationShadow,
      blurRadius: AppMetric.elevationShadowBlur,
      offset: const Offset(0, AppMetric.elevationShadowY),
    ),
  ];
}

class UnsupportedBanner extends StatelessWidget {
  const UnsupportedBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xxl,
        vertical: AppSpacing.lg,
      ),
      decoration: BoxDecoration(
        color: c.panelBackground,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        children: [
          AppIcon(
            HeroAppIcons.circleInfo,
            size: AppIconSize.lg,
            color: c.textSecondary,
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Text(
              message.l10n(context),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// App icon mark for login / about (canonical launcher asset).
class NavoLogo extends StatelessWidget {
  const NavoLogo({super.key, this.size = 72});

  static const asset = 'assets/app_icon.png';

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.card + 4);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: context.colors.elevationShadow,
            blurRadius: AppMetric.elevationShadowBlur,
            offset: const Offset(0, AppMetric.elevationShadowY),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: DisplayImage.asset(
          asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.high,
        ),
      ),
    );
  }
}

/// Typographic Navo wordmark for splash / login / about.
class NavoWordmark extends StatelessWidget {
  const NavoWordmark({
    super.key,
    this.color,
    this.fontSize = AppMetric.splashWordmarkSize,
  });

  final Color? color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Text(
      'Navo',
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: AppTextWeight.semibold,
        letterSpacing: -0.6,
        color: color ?? context.colors.textPrimary,
        decoration: TextDecoration.none,
      ),
    );
  }
}
