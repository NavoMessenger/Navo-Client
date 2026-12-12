import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/chat_wallpaper.dart';
import 'package:navo/theme/td_background_preview.dart';

ByteData svg(String id) => ByteData.sublistView(
  Uint8List.fromList(
    utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect id="$id" width="8" height="16" fill="white"/></svg>',
    ),
  ),
);
ChatWallpaper wallpaper(String asset) => ChatWallpaper(
  id: asset,
  labelKey: '',
  patternAsset: asset,
  lightColors: const [Colors.red, Colors.green, Colors.blue],
);

Future<void> flush(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('a failed builtin pattern asset is retryable on the next mount', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var attempts = 0;
    var available = false;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final asset = utf8.decode(message!.buffer.asUint8List());
      if (asset != 'test-pattern-retry.svg') return null;
      attempts++;
      return available ? svg('retry') : null;
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    bool? ready;
    Widget host(int mount) => MaterialApp(
      home: BuiltinWallpaperFill(
        key: ValueKey(mount),
        wallpaper: wallpaper('test-pattern-retry.svg'),
        brightness: Brightness.light,
        compact: true,
        onReady: (value) => ready = value,
      ),
    );
    await tester.pumpWidget(host(0));
    await flush(tester, () => ready != null);
    expect(ready, false);
    available = true;
    ready = null;
    await tester.pumpWidget(host(1));
    await flush(tester, () => ready == true);
    expect(ready, true);
    expect(attempts, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'late builtin asset completion cannot replace a newer wallpaper',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final first = Completer<ByteData?>();
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        final asset = utf8.decode(message!.buffer.asUint8List());
        if (asset == 'test-pattern-old.svg') return first.future;
        if (asset == 'test-pattern-new.svg') return svg('current');
        return null;
      });
      addTearDown(
        () => messenger.setMockMessageHandler('flutter/assets', null),
      );
      Widget host(String asset) => MaterialApp(
        home: BuiltinWallpaperFill(
          wallpaper: wallpaper(asset),
          brightness: Brightness.light,
          compact: true,
        ),
      );
      await tester.pumpWidget(host('test-pattern-old.svg'));
      await tester.pumpWidget(host('test-pattern-new.svg'));
      await flush(
        tester,
        () => find.byType(TelegramPatternWallpaper).evaluate().isNotEmpty,
      );
      expect(
        tester
            .widget<TelegramPatternWallpaper>(
              find.byType(TelegramPatternWallpaper),
            )
            .svg,
        contains('current'),
      );
      first.complete(svg('stale'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
      expect(
        tester
            .widget<TelegramPatternWallpaper>(
              find.byType(TelegramPatternWallpaper),
            )
            .svg,
        contains('current'),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
