import 'package:flutter/widgets.dart';

/// Keep the entire zoomable page and its controls above the thumbnail strip.
class DesktopMediaLayout extends StatelessWidget {
  const DesktopMediaLayout({
    super.key,
    required this.children,
    this.thumbnails,
  });

  final List<Widget> children;
  final Widget? thumbnails;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRect(child: Stack(children: children)),
        ),
        if (thumbnails != null)
          SizedBox(
            height: (constraints.maxHeight * 0.25).clamp(0.0, 92.0),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: thumbnails,
            ),
          ),
      ],
    ),
  );
}
