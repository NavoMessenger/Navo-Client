import 'dart:math' as math;

import 'package:flutter/material.dart';

enum AnchoredVerticalDirection { above, below }

enum AnchoredHorizontalAlignment { start, center, end }

@immutable
class AnchoredSurfaceGeometry {
  const AnchoredSurfaceGeometry({
    required this.rect,
    required this.direction,
    required this.safeViewport,
  });

  final Rect rect;
  final AnchoredVerticalDirection direction;
  final Rect safeViewport;

  static AnchoredSurfaceGeometry resolve({
    required Rect viewport,
    required Rect anchor,
    required Size desiredSize,
    EdgeInsets safeInsets = EdgeInsets.zero,
    EdgeInsets edgePadding = const EdgeInsets.all(8),
    double gap = 8,
    AnchoredVerticalDirection preferredDirection =
        AnchoredVerticalDirection.above,
    AnchoredHorizontalAlignment horizontalAlignment =
        AnchoredHorizontalAlignment.start,
  }) {
    final safeLeft = math.min(
      viewport.right,
      viewport.left + safeInsets.left + edgePadding.left,
    );
    final safeTop = math.min(
      viewport.bottom,
      viewport.top + safeInsets.top + edgePadding.top,
    );
    final safeRight = math.max(
      safeLeft,
      viewport.right - safeInsets.right - edgePadding.right,
    );
    final safeBottom = math.max(
      safeTop,
      viewport.bottom - safeInsets.bottom - edgePadding.bottom,
    );
    final safeViewport = Rect.fromLTRB(
      safeLeft,
      safeTop,
      safeRight,
      safeBottom,
    );

    final desiredWidth = desiredSize.width.isFinite
        ? math.max(0.0, desiredSize.width)
        : safeViewport.width;
    final desiredHeight = desiredSize.height.isFinite
        ? math.max(0.0, desiredSize.height)
        : safeViewport.height;
    final width = math.min(desiredWidth, safeViewport.width);
    final aboveSpace = math.max(0.0, anchor.top - gap - safeViewport.top);
    final belowSpace = math.max(0.0, safeViewport.bottom - anchor.bottom - gap);

    var direction = preferredDirection;
    final preferredSpace = direction == AnchoredVerticalDirection.above
        ? aboveSpace
        : belowSpace;
    final alternateSpace = direction == AnchoredVerticalDirection.above
        ? belowSpace
        : aboveSpace;
    if (preferredSpace < desiredHeight && alternateSpace > preferredSpace) {
      direction = direction == AnchoredVerticalDirection.above
          ? AnchoredVerticalDirection.below
          : AnchoredVerticalDirection.above;
    }
    final availableHeight = direction == AnchoredVerticalDirection.above
        ? aboveSpace
        : belowSpace;
    final height = math.min(desiredHeight, availableHeight);

    final rawLeft = switch (horizontalAlignment) {
      AnchoredHorizontalAlignment.start => anchor.left,
      AnchoredHorizontalAlignment.center => anchor.center.dx - width / 2,
      AnchoredHorizontalAlignment.end => anchor.right - width,
    };
    final left = rawLeft.clamp(
      safeViewport.left,
      math.max(safeViewport.left, safeViewport.right - width),
    );
    final top = direction == AnchoredVerticalDirection.above
        ? anchor.top - gap - height
        : anchor.bottom + gap;

    return AnchoredSurfaceGeometry(
      rect: Rect.fromLTWH(left.toDouble(), top, width, height),
      direction: direction,
      safeViewport: safeViewport,
    );
  }
}

typedef AnchoredSurfaceBuilder =
    Widget Function(
      BuildContext context,
      Size availableSize,
      AnchoredVerticalDirection direction,
    );

/// An overlay surface sized against its own safe viewport, including pane
/// overlays. The caller owns the [OverlayEntry] lifecycle.
class AdaptiveAnchoredSurface extends StatefulWidget {
  const AdaptiveAnchoredSurface({
    super.key,
    required this.link,
    required this.anchorKey,
    required this.desiredSize,
    required this.builder,
    this.preferredDirection = AnchoredVerticalDirection.above,
    this.horizontalAlignment = AnchoredHorizontalAlignment.start,
    this.edgePadding = const EdgeInsets.all(8),
    this.gap = 8,
    this.matchAnchorWidth = false,
  });

  final LayerLink link;
  final GlobalKey anchorKey;
  final Size desiredSize;
  final AnchoredSurfaceBuilder builder;
  final AnchoredVerticalDirection preferredDirection;
  final AnchoredHorizontalAlignment horizontalAlignment;
  final EdgeInsets edgePadding;
  final double gap;
  final bool matchAnchorWidth;

  @override
  State<AdaptiveAnchoredSurface> createState() =>
      _AdaptiveAnchoredSurfaceState();
}

class _AdaptiveAnchoredSurfaceState extends State<AdaptiveAnchoredSurface> {
  bool _retryScheduled = false;

  void _scheduleRetry() {
    if (_retryScheduled) return;
    _retryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retryScheduled = false;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final anchorContext = widget.anchorKey.currentContext;
        final anchorBox = anchorContext?.findRenderObject() as RenderBox?;
        if (anchorBox == null) {
          return const SizedBox.shrink();
        }
        if (!anchorBox.attached || !anchorBox.hasSize) {
          _scheduleRetry();
          return const SizedBox.shrink();
        }
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return const SizedBox.shrink();
        }
        final surfaceBox = context.findRenderObject() as RenderBox?;
        if (surfaceBox == null || !surfaceBox.attached || !surfaceBox.hasSize) {
          _scheduleRetry();
          return const SizedBox.shrink();
        }

        final media = MediaQuery.of(context);
        final safeInsets = EdgeInsets.fromLTRB(
          math.max(media.padding.left, media.viewPadding.left),
          math.max(media.padding.top, media.viewPadding.top),
          math.max(media.padding.right, media.viewPadding.right),
          math.max(
            math.max(media.padding.bottom, media.viewPadding.bottom),
            media.viewInsets.bottom,
          ),
        );
        final localOrigin = surfaceBox.globalToLocal(
          anchorBox.localToGlobal(Offset.zero),
        );
        final localUnitX = surfaceBox.globalToLocal(
          anchorBox.localToGlobal(const Offset(1, 0)),
        );
        final localUnitY = surfaceBox.globalToLocal(
          anchorBox.localToGlobal(const Offset(0, 1)),
        );
        final scaleX = math.max(0.0001, (localUnitX - localOrigin).distance);
        final scaleY = math.max(0.0001, (localUnitY - localOrigin).distance);
        final localBottom = surfaceBox.globalToLocal(
          anchorBox.localToGlobal(Offset(0, anchorBox.size.height)),
        );
        final safeTop = safeInsets.top + widget.edgePadding.top;
        final safeBottom =
            constraints.maxHeight -
            safeInsets.bottom -
            widget.edgePadding.bottom;
        final aboveSpace = math.max(
          0.0,
          (localOrigin.dy - safeTop) / scaleY - widget.gap,
        );
        final belowSpace = math.max(
          0.0,
          (safeBottom - localBottom.dy) / scaleY - widget.gap,
        );
        var direction = widget.preferredDirection;
        final preferredSpace = direction == AnchoredVerticalDirection.above
            ? aboveSpace
            : belowSpace;
        final alternateSpace = direction == AnchoredVerticalDirection.above
            ? belowSpace
            : aboveSpace;
        if (preferredSpace < widget.desiredSize.height &&
            alternateSpace > preferredSpace) {
          direction = direction == AnchoredVerticalDirection.above
              ? AnchoredVerticalDirection.below
              : AnchoredVerticalDirection.above;
        }
        final availableHeight = direction == AnchoredVerticalDirection.above
            ? aboveSpace
            : belowSpace;
        final safeWidth = math.max(
          0.0,
          (constraints.maxWidth -
                  safeInsets.horizontal -
                  widget.edgePadding.horizontal) /
              scaleX,
        );
        final desiredWidth = widget.matchAnchorWidth
            ? anchorBox.size.width
            : widget.desiredSize.width;
        final width = math.min(desiredWidth, safeWidth);
        final height = math.min(widget.desiredSize.height, availableHeight);
        if (width <= 0 || height <= 0) {
          return const SizedBox.shrink();
        }

        final rtl = Directionality.of(context) == TextDirection.rtl;
        final horizontal = switch (widget.horizontalAlignment) {
          AnchoredHorizontalAlignment.start => rtl ? 1.0 : -1.0,
          AnchoredHorizontalAlignment.center => 0.0,
          AnchoredHorizontalAlignment.end => rtl ? -1.0 : 1.0,
        };
        // Resolve against this pane, in physical left-to-right coordinates.
        // The follower's offset is in the target's local coordinate space.
        final left =
            localOrigin.dx +
            (anchorBox.size.width - width) * scaleX * (horizontal + 1) / 2;
        final minLeft = safeInsets.left + widget.edgePadding.left;
        final maxLeft = math.max(
          minLeft,
          constraints.maxWidth -
              safeInsets.right -
              widget.edgePadding.right -
              width * scaleX,
        );
        final shiftX = (left.clamp(minLeft, maxLeft) - left) / scaleX;
        final targetAnchor = Alignment(
          horizontal,
          direction == AnchoredVerticalDirection.above ? -1 : 1,
        );
        final followerAnchor = Alignment(
          horizontal,
          direction == AnchoredVerticalDirection.above ? 1 : -1,
        );
        // Overlay gives non-positioned entries tight full-screen constraints.
        // A follower must instead participate with its content size; otherwise
        // followerAnchor is resolved against the whole window and the panel is
        // shifted or clipped, especially under app-level scaling transforms.
        return UnconstrainedBox(
          alignment: Alignment.topLeft,
          child: CompositedTransformFollower(
            link: widget.link,
            showWhenUnlinked: false,
            targetAnchor: targetAnchor,
            followerAnchor: followerAnchor,
            offset: Offset(
              shiftX,
              direction == AnchoredVerticalDirection.above
                  ? -widget.gap
                  : widget.gap,
            ),
            child: SizedBox(
              width: width,
              height: height,
              child: ClipRect(
                child: widget.builder(context, Size(width, height), direction),
              ),
            ),
          ),
        );
      },
    );
  }
}

BoxConstraints normalizeViewportConstraints({
  required Size viewport,
  required double maxWidth,
  required double maxHeight,
  double minWidth = 0,
  double minHeight = 0,
  EdgeInsets padding = EdgeInsets.zero,
}) {
  final availableWidth = math.max(0.0, viewport.width - padding.horizontal);
  final availableHeight = math.max(0.0, viewport.height - padding.vertical);
  final resolvedMaxWidth = math.min(math.max(0.0, maxWidth), availableWidth);
  final resolvedMaxHeight = math.min(math.max(0.0, maxHeight), availableHeight);
  return BoxConstraints(
    minWidth: math.min(math.max(0.0, minWidth), resolvedMaxWidth),
    maxWidth: resolvedMaxWidth,
    minHeight: math.min(math.max(0.0, minHeight), resolvedMaxHeight),
    maxHeight: resolvedMaxHeight,
  );
}
