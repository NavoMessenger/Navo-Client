import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_bubble.dart';

void main() {
  test('attachment width leaves a gutter and fits narrow panes', () {
    for (final pane in [80.0, 240.0, 360.0, 800.0]) {
      expect(chatMediaMaxWidth(pane), lessThan(pane));
      expect(chatMediaMaxWidth(pane), greaterThan(0));
    }
    expect(chatMediaMaxWidth(360), closeTo(316.8, 0.01));
  });
  test('portrait caption uses wide square card instead of narrow text column', () {
    expect(chatCaptionMediaSize(const Size(180, 320), 320, grouped: true),
        const Size(320, 320));
  });
  test('landscape and ungrouped media retain their height and geometry', () {
    expect(chatCaptionMediaSize(const Size(320, 180), 320, grouped: true),
        const Size(320, 180));
    expect(chatCaptionMediaSize(const Size(180, 320), 320, grouped: false),
        const Size(180, 320));
  });
  test('long-image decode cache preserves the source aspect ratio', () {
    final decoded = chatMediaDecodeSize(
      sourceWidth: 1080,
      sourceHeight: 5400,
      logicalBounds: const Size(320, 320),
      devicePixelRatio: 3,
    )!;
    expect(decoded.width / decoded.height, closeTo(0.2, 0.0001));
    expect(decoded.height, closeTo(960, 0.01));
    expect(decoded.width, closeTo(192, 0.01));
  });
}
