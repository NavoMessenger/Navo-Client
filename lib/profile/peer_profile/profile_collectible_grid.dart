import 'package:flutter/rendering.dart';

/// Profile gifts and community badges share the same density and proportions.
SliverGridDelegate profileCollectibleGrid(
  double width, {
  double labelScale = 1,
}) {
  // Preserve the usual density at normal sizes and give larger labels room
  // before they would overlap the collectible or its controls.
  final effective = width / labelScale.clamp(1.0, 1.8);
  final columns = effective < 184
      ? 1
      : effective < 280
      ? 2
      : effective < 600
      ? 3
      : (effective / 200).ceil();
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: 8,
    mainAxisSpacing: 8,
    childAspectRatio: .82,
  );
}
