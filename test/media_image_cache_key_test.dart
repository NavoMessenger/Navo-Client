import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'resized media provider can be reconstructed for exact eviction',
    () async {
      final file = File('/tmp/navo-media-cache-key.jpg');
      final rendered = ResizeImage(
        FileImage(file),
        width: 2048,
        height: 2048,
        policy: ResizeImagePolicy.fit,
      );
      final released = ResizeImage(
        FileImage(file),
        width: 2048,
        height: 2048,
        policy: ResizeImagePolicy.fit,
      );

      final renderedKey = await rendered.obtainKey(ImageConfiguration.empty);
      final releasedKey = await released.obtainKey(ImageConfiguration.empty);
      final bareKey = await FileImage(file).obtainKey(ImageConfiguration.empty);

      expect(releasedKey, renderedKey);
      expect(bareKey, isNot(renderedKey));
    },
  );

  testWidgets('exact resized provider eviction removes the decoded cache key', (
    tester,
  ) async {
    final cache = tester.binding.imageCache;
    cache.clear();
    cache.clearLiveImages();
    final provider = ResizeImage(
      FileImage(File('assets/app_icon.png')),
      width: 256,
      height: 256,
      policy: ResizeImagePolicy.fit,
    );
    final key = await provider.obtainKey(ImageConfiguration.empty);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Image(image: provider),
      ),
    );
    await tester.pumpAndSettle();
    expect(cache.containsKey(key), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final reconstructed = ResizeImage(
      FileImage(File('assets/app_icon.png')),
      width: 256,
      height: 256,
      policy: ResizeImagePolicy.fit,
    );
    await reconstructed.evict();
    expect(cache.containsKey(key), isFalse);
  });
}
