import 'package:flutter/material.dart';

import 'ui_components.dart';

/// The 34px square fits entirely inside the Dock's 50px circular mask.
/// Unlike expanded tabs, neither the icon nor badge paints at negative offsets.
class CompactDockIcon extends StatelessWidget {
  const CompactDockIcon({super.key, required this.icon, required this.unread});

  final IconData icon;
  final int unread;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 34,
    child: Stack(
      children: [
        Align(alignment: Alignment.bottomCenter, child: Icon(icon, size: 24)),
        if (unread > 0)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: UnreadBadge(count: unread),
            ),
          ),
      ],
    ),
  );
}
