import 'package:flutter/material.dart';
import '../components/navo_glass_components.dart';

import '../theme/glass_surface_style.dart';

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
    final scheme = Theme.of(context).colorScheme;
    final color = danger
        ? scheme.error
        : active
        ? scheme.primary
        : onDarkMedia
        ? Colors.white
        : scheme.onSurface;
    return Semantics(
      button: true,
      enabled: onPressed != null && !busy,
      toggled: danger ? null : active,
      label: label,
      child: Tooltip(
        message: label,
        child: SizedBox(
          width: size + 30,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NavoGlassIconButton(
                semantic: GlassSemantic.mediaControl,
                size: size,
                tint: danger
                    ? scheme.error
                    : active
                    ? scheme.primary
                    : null,
                semanticLabel: label,
                onPressed: busy ? null : onPressed,
                icon: busy
                    ? SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: color,
                        ),
                      )
                    : Icon(icon, color: color, size: size * .43),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: onDarkMedia ? Colors.white : scheme.onSurface,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
