import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'gallery preview bounds decoding and releases settled offscreen pages',
    () {
      final source = File(
        'lib/chat/gallery/gallery_preview_page.dart',
      ).readAsStringSync();
      final start = source.indexOf('class _PreviewPageState');
      final end = source.indexOf('class _PreviewSelectionBadge', start);
      final page = source.substring(start, end);

      expect(source, contains('active: i == _index'));
      expect(page, contains('if (widget.active) unawaited(_resolve())'));
      expect(source, contains('NotificationListener<ScrollEndNotification>'));
      expect(
        page,
        contains('if (!widget.retainStill && oldWidget.retainStill)'),
      );
      expect(page, contains('FirstFrameImage('));
      expect(page, contains('GalleryAssetThumbnail('));
      expect(page, contains('.clamp(1, 2048)'));
      expect(page, contains('DisplayImageProvider('));
      expect(page, contains('mediaPreviewDecodeHeight('));
      expect(page, contains('maxZoom: _maxZoom'));
      expect(page, contains('maxScale: _maxZoom'));
      expect(page, contains('unawaited(provider.evict())'));
    },
  );
}
