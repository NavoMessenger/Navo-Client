import 'package:flutter/rendering.dart';

/// Profile gifts and community badges share the same density and proportions.
SliverGridDelegate profileCollectibleGrid(double width) {
  final columns = width < 280
      ? 2
      : width < 600
      ? 3
      : (width / 200).ceil();
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: 8,
    mainAxisSpacing: 8,
    childAspectRatio: .82,
  );
}
