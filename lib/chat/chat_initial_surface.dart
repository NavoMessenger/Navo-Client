import 'package:flutter/widgets.dart';

/// Never replace the scrollable when an initial request or landing fails.
/// Keeping this first child in place preserves its ScrollPosition and keys.
class ChatInitialSurface extends StatelessWidget {
  const ChatInitialSurface({
    super.key,
    required this.revealed,
    required this.child,
    this.status,
  });

  final bool revealed;
  final Widget child;
  final Widget? status;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      IgnorePointer(
        ignoring: !revealed,
        child: ExcludeFocus(
          excluding: !revealed,
          child: Opacity(opacity: revealed ? 1 : 0, child: child),
        ),
      ),
      if (status != null)
        Center(child: Semantics(liveRegion: true, child: status)),
    ],
  );
}
