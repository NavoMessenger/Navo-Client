import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/profile/peer_profile/profile_collectible_grid.dart';

void main() {
  test('shared gift and badge density supports phones and wide windows', () {
    for (final width in [240.0, 312.0, 382.0, 792.0, 1272.0]) {
      final delegate =
          profileCollectibleGrid(width)
              as SliverGridDelegateWithFixedCrossAxisCount;
      final tileWidth =
          (width - (delegate.crossAxisCount - 1) * 8) / delegate.crossAxisCount;
      expect(tileWidth, lessThanOrEqualTo(200));
      expect(delegate.childAspectRatio, .82);
      expect(delegate.mainAxisSpacing, delegate.crossAxisSpacing);
    }
    expect(
      (profileCollectibleGrid(382) as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      3,
    );
  });
}
