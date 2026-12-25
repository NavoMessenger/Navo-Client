//
//  profile_actions_bar.dart
//
//  Telegram-style icon + label action strip for peer profiles.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../../theme/app_theme.dart';
import 'peer_profile_mode.dart';

class ProfileActionsBar extends StatelessWidget {
  const ProfileActionsBar({
    super.key,
    required this.actions,
    required this.onAction,
    this.onColoredHeader = false,
    this.circular = false,
  });

  final List<ProfileActionSpec> actions;
  final ValueChanged<ProfileActionKind> onAction;
  final bool onColoredHeader;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final c = context.colors;
    final surface = onColoredHeader
        ? Colors.white.withValues(alpha: 0.18)
        : null;
    if (circular) {
      final labelColor = onColoredHeader ? Colors.white : c.textPrimary;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final action in actions)
                  Expanded(
                    child: DesktopClickable(
                      onTap: () => onAction(action.kind),
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox.square(
                            dimension: 54,
                            child: glassSurface(
                              semantic: GlassSemantic.control,
                              blur: GlassBlur.thin,
                              borderRadius: BorderRadius.circular(27),
                              child: Center(
                                child: AppIcon(
                                  action.icon,
                                  size: 23,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            AppStrings.t(action.labelKey),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption(
                              labelColor,
                              weight: AppTextWeight.medium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Row(
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: _ActionButton(
                spec: actions[i],
                onTap: () => onAction(actions[i].kind),
                // Buttons keep a light glass surface regardless of the header
                // color, so the foreground must stay dark/brand for contrast.
                // White-on-white (light surface over a light page background)
                // made colored-header buttons unreadable.
                accent: actions[i].destructive
                    ? context.colors.danger
                    : context.colors.action,
                labelColor: actions[i].destructive
                    ? context.colors.danger
                    : c.textPrimary,
                surface: surface,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.spec,
    required this.onTap,
    required this.accent,
    required this.labelColor,
    required this.surface,
  });

  final ProfileActionSpec spec;
  final VoidCallback onTap;
  final Color accent;
  final Color labelColor;
  final Color? surface;

  @override
  Widget build(BuildContext context) {
    final color = accent;
    return DesktopClickable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: glassSurface(
        semantic: GlassSemantic.control,
        blur: GlassBlur.thin,
        borderRadius: BorderRadius.circular(AppRadius.control),
        height: 58,
        fill: surface,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(spec.icon, size: 22, color: color),
            const SizedBox(height: 4),
            Text(
              AppStrings.t(spec.labelKey),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.tiny(
                labelColor,
                weight: AppTextWeight.semibold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
