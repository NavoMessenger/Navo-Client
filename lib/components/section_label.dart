import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// One section-label treatment across grouped forms, lists, and settings.
class NavoSectionLabel extends StatelessWidget {
  const NavoSectionLabel({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsetsDirectional.fromSTEB(16, 24, 16, 8),
  });
  final Widget title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: DefaultTextStyle.merge(
      style: AppTextStyle.footnote(
        context.colors.textSecondary,
        weight: AppTextWeight.semibold,
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 13,
            decoration: BoxDecoration(
              color: context.colors.linkBlue,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Semantics(header: true, child: title)),
          if (trailing != null) ...[
            const SizedBox(width: AppSpacing.md),
            trailing!,
          ],
        ],
      ),
    ),
  );
}
