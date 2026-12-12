import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Reports child layout size changes to [onSize].
class MeasureSize extends SingleChildRenderObjectWidget {
  const MeasureSize({super.key, required this.onSize, required Widget child})
    : super(child: child);

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return RenderMeasureSize(onSize);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderMeasureSize renderObject,
  ) {
    renderObject.onSize = onSize;
  }
}

class RenderMeasureSize extends RenderProxyBox {
  RenderMeasureSize(this.onSize);

  ValueChanged<Size> onSize;
  Size? _last;
  @override
  void performLayout() {
    super.performLayout();
    final size = this.size;
    if (_last == size) return;
    _last = size;
    // Defer to avoid setState during layout.
    scheduleMicrotask(() {
      if (!attached) return;
      onSize(size);
    });
  }
}
