import 'package:flutter/widgets.dart';

import 'measure_size.dart';
import 'scroll_edge_frost.dart';

/// Paints a scrollable across the viewport beneath independently painted bars.
/// Apply the measured insets to the scroll content so both endpoints can be
/// reached without reducing the painted viewport.
class ScrollUnderChrome extends StatefulWidget {
  const ScrollUnderChrome({
    super.key,
    required this.bodyBuilder,
    this.header = const SizedBox.shrink(),
    this.footer = const SizedBox.shrink(),
    this.frostFooter = false,
  });

  final Widget Function(BuildContext context, EdgeInsets insets) bodyBuilder;
  final Widget header;
  final Widget footer;
  final bool frostFooter;

  @override
  State<ScrollUnderChrome> createState() => _ScrollUnderChromeState();
}

class _ScrollUnderChromeState extends State<ScrollUnderChrome> {
  double? _top;
  double? _bottom;

  void _reportTop(Size size) {
    if (_top == size.height) return;
    setState(() => _top = size.height);
  }

  void _reportBottom(Size size) {
    if (_bottom == size.height) return;
    setState(() => _bottom = size.height);
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (_top case final top?)
        if (_bottom case final bottom?)
          KeyedSubtree(
            key: const ValueKey('scroll-under-body'),
            child: widget.bodyBuilder(
              context,
              EdgeInsets.only(top: top, bottom: bottom),
            ),
          ),
      if (widget.frostFooter)
        if (_bottom case final bottom? when bottom > 0)
          Positioned.fill(
            key: const ValueKey('scroll-under-footer-frost'),
            child: ScrollEdgeFrost(insets: EdgeInsets.only(bottom: bottom)),
          ),
      PositionedDirectional(
        key: const ValueKey('scroll-under-header'),
        top: 0,
        start: 0,
        end: 0,
        child: MeasureSize(onSize: _reportTop, child: widget.header),
      ),
      PositionedDirectional(
        key: const ValueKey('scroll-under-footer'),
        bottom: 0,
        start: 0,
        end: 0,
        child: MeasureSize(onSize: _reportBottom, child: widget.footer),
      ),
    ],
  );
}
