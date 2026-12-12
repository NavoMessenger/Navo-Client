import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chat media group decodes only the active still page', () {
    final source = File('lib/chat/full_image_viewer.dart').readAsStringSync();
    final start = source.indexOf('class _ViewerPageState');
    final end = source.indexOf('class _ViewerVideoPage', start);
    final page = source.substring(start, end);

    expect(page, contains('} else if (widget.active) {'));
    expect(page, contains('if (!widget.active) {'));
    expect(page, contains('cacheWidth: 512'));
    expect(page, matches(RegExp(r'\.clamp\(\s*1,\s*2560\s*\)')));
    expect(page, contains('ResizeImagePolicy.fit'));
    expect(page, contains('height: cacheWidth'));
    expect(page, contains('unawaited(provider.evict())'));
  });

  test('the filmstrip uses two-axis thumbnail decode bounds', () {
    final source = File('lib/chat/full_image_viewer.dart').readAsStringSync();
    final bounds = source.indexOf('fitDecodeBounds: true');
    expect(bounds, greaterThan(0));
    final thumbnail = source.substring(bounds - 230, bounds + 490);
    expect(thumbnail, contains('MediaImageLoadIntent.thumbnail'));
    expect(thumbnail, contains('cacheWidth:'));
    expect(thumbnail, contains('cacheHeight:'));
  });

  test('entering a video only checks native PiP support', () {
    final source = File('lib/chat/video_player_view.dart').readAsStringSync();
    expect(source, isNot(contains('prepareVideoPictureInPicture(')));
    expect(source, isNot(contains('updatePreparedVideoPictureInPicture(')));
    expect(source, contains('enterVideoPictureInPicture('));
  });
}
