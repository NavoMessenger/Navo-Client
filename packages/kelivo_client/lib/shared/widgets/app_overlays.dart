import 'package:provider/provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:flutter/material.dart';

import 'snackbar.dart';
import 'tts_floating_player.dart';

class AppOverlays extends StatelessWidget {
  const AppOverlays({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Overlay.wrap(
      child: Stack(
        children: [
          AppSnackBarOverlay(child: child),
          if (context.select<SettingsProvider,bool>((s)=>s.hasAnyActiveModel))
          const Material(
            type: MaterialType.transparency,
            child: TtsFloatingPlayer(),
          ),
        ],
      ),
    );
  }
}
