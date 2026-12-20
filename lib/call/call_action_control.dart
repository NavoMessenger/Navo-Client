import 'package:flutter/material.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';

import '../theme/app_theme.dart';

/// A labelled call action shared by private calls, group calls and live streams.
/// The media surface stays opaque; only the action itself uses the app's glass.
class CallActionControl extends StatelessWidget {
  const CallActionControl({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
    this.danger = false,
    this.busy = false,
    this.onDarkMedia = false,
    this.size = 52,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;
  final bool danger;
  final bool busy;
  final bool onDarkMedia;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tint = danger
        ? AppTheme.dangerFill
        : active
        ? c.action
        : null;
    final foreground = active && !danger ? c.onAction : Colors.white;
    return Semantics(
      button: true,
      enabled: onPressed != null && !busy,
      toggled: danger ? null : active,
      label: label,
      child: SizedBox(
        width: size + 30,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NavoGlassIconButton.media(
              size: size,
              tint: tint,
              semanticLabel: label,
              onPressed: busy ? null : onPressed,
              icon: busy
                  ? NavoBusyIndicator(size: 22, foreground: foreground)
                  : Icon(icon, color: foreground, size: size * .43),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: onDarkMedia ? Colors.white : c.textPrimary,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
