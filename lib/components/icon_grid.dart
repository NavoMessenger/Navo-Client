//
//  icon_grid.dart
//
//  Lays out fixed-width icon tiles (avatar/glyph + label) in tight rows. Unlike
//  GridView + childAspectRatio — where each cell's height is derived from its
//  width and dwarfs the content, leaving huge vertical slack — this measures the
//  row width, fixes each tile's width, and lets the tile keep its own (content)
//  height. Row gap = [runSpacing]; the whole grid hugs its content.
//

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import 'desktop.dart';

class IconGrid extends StatelessWidget {
  const IconGrid({
    super.key,
    required this.perRow,
    required this.children,
    this.spacing = 8,
    this.runSpacing = 14,
    this.minTileWidth = 0,
  });

  final int perRow;
  final double spacing;
  final double runSpacing;
  final double minTileWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns =
            ((constraints.maxWidth + spacing) / (minTileWidth + spacing))
                .clamp(1, perRow)
                .floor();
        final tileW =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: runSpacing,
          children: [
            for (final child in children) SizedBox(width: tileW, child: child),
          ],
        );
      },
    );
  }
}

class IconGridAction extends StatelessWidget {
  const IconGridAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.badge,
  }) : panelColor = null;

  const IconGridAction.compact({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required Color this.panelColor,
    this.badge,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? badge;
  final Color? panelColor;

  @override
  Widget build(BuildContext context) {
    if (panelColor case final panel?) return _compact(context, panel);

    final surface = opaqueSurfaceColor(context, elevated: true);
    final foreground = readableForeground(
      surface,
      preferred: context.colors.textPrimary,
    );
    final radius = BorderRadius.circular(AppRadius.control + 2);
    return Material(
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: context.colors.divider, width: .5),
      ),
      child: DesktopClickable(
        onTap: onTap,
        tooltip: label,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: foreground, size: 22),
              const SizedBox(height: 5),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption(
                  foreground,
                  weight: AppTextWeight.semibold,
                ),
              ),
              if (badge case final text?)
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: AppTextStyle.tiny(
                    readableForeground(surface, preferred: AppTheme.brand),
                    weight: AppTextWeight.semibold,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compact(BuildContext context, Color panel) {
    final colors = context.colors;
    final iconFill = Color.alphaBlend(colors.searchFill, panel);
    final radius = BorderRadius.circular(AppRadius.control + 2);
    return DesktopClickable(
      onTap: onTap,
      tooltip: label,
      borderRadius: radius,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: iconFill,
                    borderRadius: radius,
                    border: Border.all(color: colors.divider, width: .5),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: 22,
                    color: readableForeground(
                      iconFill,
                      preferred: colors.textPrimary,
                    ),
                  ),
                ),
                if (badge case final text?)
                  PositionedDirectional(
                    top: -2,
                    end: -3,
                    child: Container(
                      constraints: const BoxConstraints(
                        maxWidth: 54,
                        maxHeight: 15,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.brand,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        border: Border.all(color: panel, width: 1),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          text,
                          maxLines: 1,
                          style: AppTextStyle.tiny(
                            AppTheme.brandForeground,
                            weight: AppTextWeight.semibold,
                          ).copyWith(fontSize: 9, height: 1.1),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption(
                readableForeground(panel, preferred: colors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
