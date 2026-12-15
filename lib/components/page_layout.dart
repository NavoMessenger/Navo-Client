import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/glass_performance_controller.dart';
import '../theme/glass_surface_style.dart';
import '../theme/glass_visual_policy.dart';
import 'navo_glass_components.dart';

export 'section_label.dart';

/// Shared geometry for transparent page chrome. Insets belong here, rather
/// than being reimplemented by each search, picker, or settings screen.
class NavoPageToolbar extends StatelessWidget {
  const NavoPageToolbar({
    super.key,
    required this.child,
    this.height = AppMetric.navHeaderHeight,
    this.padding = AppInsets.navHeader,
    this.includeTopInset = true,
  });

  final Widget child;
  final double height;
  final EdgeInsetsGeometry padding;
  final bool includeTopInset;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final resolved = padding.resolve(Directionality.of(context));
    final scaledTitle = MediaQuery.textScalerOf(
      context,
    ).scale(AppTextSize.title);
    return Padding(
      padding: EdgeInsets.only(top: includeTopInset ? safe.top : 0),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: math.max(height, scaledTitle + 16),
        ),
        child: Padding(
          padding: resolved.copyWith(
            left: resolved.left + safe.left,
            right: resolved.right + safe.right,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Title/leading/action slots shared by root pages and routed detail pages.
/// This is intentionally transparent: individual controls own their material.
class NavoPageHeader extends StatelessWidget {
  const NavoPageHeader({
    super.key,
    required this.title,
    this.leading,
    this.subtitle,
    this.trailing,
    this.bottom,
    this.height = AppMetric.navHeaderHeight,
    this.padding = AppInsets.navHeader,
    this.includeTopInset = true,
    this.gap = AppSpacing.lg,
  });

  final Widget title;
  final Widget? leading;
  final Widget? subtitle;
  final Widget? trailing;
  final Widget? bottom;
  final double height;
  final EdgeInsetsGeometry padding;
  final bool includeTopInset;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NavoPageToolbar(
          height: height,
          padding: padding,
          includeTopInset: includeTopInset,
          child: NavoActionRow(
            children: [
              if (leading != null) ...[leading!, SizedBox(width: gap)],
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DefaultTextStyle.merge(
                        style: AppTextStyle.title(
                          c.textPrimary,
                          weight: AppTextWeight.semibold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        child: Semantics(header: true, child: title),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: AppSpacing.xxs),
                        DefaultTextStyle.merge(
                          style: AppTextStyle.footnote(c.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          child: subtitle!,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (trailing != null) ...[SizedBox(width: gap), trailing!],
            ],
          ),
        ),
        ?bottom,
      ],
    );
  }
}

/// Readable content width for settings, management and form routes. Chat
/// transcripts, grids and media keep their own full-width layout policies.
class NavoPageContent extends StatelessWidget {
  const NavoPageContent({super.key, required this.child, this.maxWidth = 760});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final style = glassStyleOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient:
            style.isReduced || style.mode == GlassPerformanceMode.powerSave
            ? null
            : context.colors.atmosphere(
                context,
                base: Colors.transparent,
                vivid: GlassVisualPolicy.vivid(style),
              ),
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }
}
