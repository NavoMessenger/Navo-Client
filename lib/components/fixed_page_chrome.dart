import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';

/// Keeps a page's toolbar outside its scrolling viewport. The toolbar has
/// its own reading surface, including the top safe area supplied by the header.
class NavoFixedChrome extends StatelessWidget {
  const NavoFixedChrome({
    super.key,
    required this.header,
    required this.body,
    this.footer,
    this.bodyBackgroundColor,
  });

  final Widget header;
  final Widget body;
  final Widget? footer;
  final Color? bodyBackgroundColor;

  @override
  Widget build(BuildContext context) {
    final surface = opaqueSurfaceColor(context);
    final divider = BorderSide(color: context.colors.divider, width: .5);
    return ColoredBox(
      color: bodyBackgroundColor ?? surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: surface,
              border: Border(bottom: divider),
            ),
            child: header,
          ),
          Expanded(child: body),
          if (footer case final actions?)
            DecoratedBox(
              decoration: BoxDecoration(
                color: surface,
                border: Border(top: divider),
              ),
              child: actions,
            ),
        ],
      ),
    );
  }
}
