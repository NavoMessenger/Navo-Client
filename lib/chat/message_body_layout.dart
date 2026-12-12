import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

abstract interface class MessageLineGeometry {
  List<Rect> get messageLineRects;
}

class MessageReactionWrap extends MultiChildRenderObjectWidget {
  MessageReactionWrap({super.key, required super.children});
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReactionWrap(Directionality.of(context));
  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderReactionWrap object,
  ) {
    object.textDirection = Directionality.of(context);
  }
}

class _RenderReactionWrap extends RenderWrap implements MessageLineGeometry {
  _RenderReactionWrap(TextDirection direction)
    : super(spacing: 6, runSpacing: 6, textDirection: direction);
  @override
  List<Rect> messageLineRects = const [];
  @override
  void performLayout() {
    super.performLayout();
    final rects = <Rect>[];
    visitChildren((child) {
      if (child is RenderBox) {
        rects.add((child.parentData! as WrapParentData).offset & child.size);
      }
    });
    messageLineRects = rects;
  }
}

/// Both children are laid out at full available width. Only the last painted
/// text line determines whether the footer fits; earlier lines never narrow.
class MessageBodyLayout extends MultiChildRenderObjectWidget {
  MessageBodyLayout({
    super.key,
    required Widget body,
    required Widget footer,
    this.forceFooterLine = false,
  }) : super(children: [body, footer]);
  final bool forceFooterLine;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMessageBodyLayout(forceFooterLine);
  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderMessageBodyLayout object,
  ) {
    object.forceFooterLine = forceFooterLine;
  }
}

class _BodyParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderMessageBodyLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BodyParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BodyParentData> {
  _RenderMessageBodyLayout(this._forceFooterLine);
  bool _forceFooterLine;
  set forceFooterLine(bool value) {
    if (_forceFooterLine == value) return;
    _forceFooterLine = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BodyParentData)
      child.parentData = _BodyParentData();
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    firstChild!.getMinIntrinsicWidth(height),
    lastChild!.getMinIntrinsicWidth(height),
  );
  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild!.getMaxIntrinsicWidth(height) +
      6 +
      lastChild!.getMaxIntrinsicWidth(height);
  @override
  double computeMinIntrinsicHeight(double width) =>
      firstChild!.getMinIntrinsicHeight(width) +
      lastChild!.getMinIntrinsicHeight(width);
  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  Rect? _lastLine(RenderBox body) {
    Rect? result;
    void include(Rect r) {
      if (result == null || r.bottom > result!.bottom + 1) {
        result = r;
      } else if ((r.bottom - result!.bottom).abs() <= 1) {
        result = result!.expandToInclude(r);
      }
    }

    void visit(RenderObject node) {
      List<TextBox>? boxes;
      if (node is MessageLineGeometry) {
        for (final rect in (node as MessageLineGeometry).messageLineRects) {
          include(MatrixUtils.transformRect(node.getTransformTo(body), rect));
        }
        return;
      }
      if (node is RenderParagraph) {
        boxes = node.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: node.text.toPlainText().length,
          ),
        );
      } else if (node is RenderEditable) {
        boxes = node.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: node.text?.toPlainText().length ?? 0,
          ),
        );
      }
      if (boxes != null && boxes.isNotEmpty) {
        final transform = node.getTransformTo(body);
        for (final box in boxes) {
          final r = MatrixUtils.transformRect(transform, box.toRect());
          include(r);
        }
      } else {
        node.visitChildren(visit);
      }
    }

    visit(body);
    return result;
  }

  @override
  void performLayout() {
    final body = firstChild!;
    final footer = lastChild!;
    final width = constraints.maxWidth.isFinite
        ? constraints.maxWidth
        : computeMaxIntrinsicWidth(double.infinity);
    body.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    footer.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    (body.parentData! as _BodyParentData).offset = Offset.zero;
    final line = _forceFooterLine ? null : _lastLine(body);
    final footerX = math.max(0.0, width - footer.size.width);
    final fits =
        line != null &&
        line.right + 6 <= footerX &&
        footer.size.height <= line.height + 2 &&
        body.size.height >= footer.size.height;
    final y = fits
        ? body.size.height - footer.size.height
        : body.size.height + 2;
    (footer.parentData! as _BodyParentData).offset = Offset(footerX, y);
    size = constraints.constrain(Size(width, y + footer.size.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
