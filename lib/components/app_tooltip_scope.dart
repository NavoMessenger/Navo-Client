import 'package:flutter/material.dart';

/// One policy for every engine, including Navigator/Overlay routes and
/// tooltips created internally by framework or third-party controls.
class AppTooltipScope extends StatelessWidget {
  const AppTooltipScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      TooltipVisibility(visible: false, child: child);
}
