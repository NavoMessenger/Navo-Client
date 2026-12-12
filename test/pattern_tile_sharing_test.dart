import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/pattern_tile_repository.dart';
import 'package:navo/theme/td_background_preview.dart';

void main() {
  testWidgets(
    'resize reuses its decode bucket and changes quality only across buckets',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      const svg =
          '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024"><path fill="white" d="M0 0h512v1024H0z"/></svg>';
      Widget host(double edge) => MaterialApp(
        home: TelegramPatternWallpaper(
          fills: const [Colors.blue, Colors.green],
          inverted: false,
          intensity: 50,
          brightness: Brightness.light,
          svg: svg,
          targetSize: Size.square(edge),
        ),
      );
      ui.Image? image() {
        for (final paint in tester.widgetList<CustomPaint>(
          find.byType(CustomPaint),
        )) {
          if (paint.painter case final WallpaperCompositorPainter painter)
            return painter.tileImage;
        }
        return null;
      }

      Future<void> decoded(int width) async {
        for (var i = 0; i < 100 && image()?.width != width; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(image()?.width, width);
      }

      await tester.pumpWidget(host(500));
      await decoded(512);
      final first = image()!;
      await tester.pumpWidget(host(510));
      await tester.pump();
      expect(identical(image(), first), true);
      await tester.pumpWidget(host(700));
      await decoded(704);
      await tester.pump();
      expect(first.debugDisposed, true);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'eight concurrent owners decode once and last release frees the pixels',
    (tester) async {
      final repository = PatternTileRepository();
      final original = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(Colors.white, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(8, 8);
        picture.dispose();
        return image;
      });
      final gate = Completer<ui.Image?>();
      var decodes = 0;
      final pending = [
        for (var i = 0; i < 8; i++)
          repository.acquire(
            source: 'same-pattern',
            edge: 256,
            decode: () {
              decodes++;
              return gate.future;
            },
          ),
      ];
      expect(decodes, 1);
      gate.complete(original);
      final leases = await Future.wait(pending);
      expect(leases.every((lease) => lease!.image.isCloneOf(original!)), true);
      expect(repository.entryCount, 1);
      expect(repository.decodedBytes, 8 * 8 * 4);
      for (final lease in leases.take(7)) {
        lease!.release();
        lease.release();
      }
      expect(original!.debugDisposed, false);
      expect(leases.last!.image.debugDisposed, false);
      leases.last!.release();
      expect(original.debugDisposed, true);
      expect(repository.entryCount, 0);
      expect(repository.decodedBytes, 0);
    },
  );
  test('failed pattern decodes release their entries and can retry', () async {
    final repository = PatternTileRepository();
    var decodes = 0;
    Future<PatternTileLease?> acquire() => repository.acquire(
      source: 'bad',
      edge: 256,
      decode: () async {
        decodes++;
        throw StateError('decode');
      },
    );
    expect(await acquire(), null);
    expect(repository.entryCount, 0);
    expect(await acquire(), null);
    expect(decodes, 2);
    expect(repository.entryCount, 0);
  });
  testWidgets(
    'hidden retained pattern releases pixels and reacquires them on return',
    (tester) async {
      const svg =
          '<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256"><path fill="#ffffff" d="M0 0h128v256H0z"/></svg>';
      Widget host(bool visible) => MaterialApp(
        home: TickerMode(
          enabled: visible,
          child: const TelegramPatternWallpaper(
            fills: [Colors.blue, Colors.green],
            inverted: false,
            intensity: 50,
            brightness: Brightness.light,
            svg: svg,
            compact: true,
          ),
        ),
      );
      final repository = PatternTileRepository.shared;
      await tester.pumpWidget(host(true));
      for (
        var attempt = 0;
        attempt < 100 && repository.decodedBytes == 0;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(repository.decodedBytes, greaterThan(0));
      await tester.pumpWidget(host(false));
      await tester.pump();
      expect(repository.entryCount, 0);
      expect(repository.decodedBytes, 0);
      await tester.pumpWidget(host(true));
      for (
        var attempt = 0;
        attempt < 100 && repository.decodedBytes == 0;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(repository.decodedBytes, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(repository.entryCount, 0);
    },
  );
  testWidgets(
    'portrait pattern respects a long-edge bound and never upscales',
    (tester) async {
      late Directory directory;
      late File file;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'navo-pattern-bound-',
        );
        file = File('${directory.path}/portrait.png');
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(Colors.white, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(128, 512);
        picture.dispose();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await file.writeAsBytes(bytes!.buffer.asUint8List());
      });
      addTearDown(() => directory.delete(recursive: true));
      await tester.pumpWidget(
        MaterialApp(
          home: TelegramPatternWallpaper(
            fills: const [Colors.blue, Colors.green],
            inverted: false,
            intensity: 50,
            brightness: Brightness.light,
            rasterPath: file.path,
            compact: true,
          ),
        ),
      );
      ui.Image? decoded;
      for (var attempt = 0; attempt < 100 && decoded == null; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        for (final paint in tester.widgetList<CustomPaint>(
          find.byType(CustomPaint),
        )) {
          if (paint.painter.runtimeType.toString() ==
              'WallpaperCompositorPainter') {
            decoded = (paint.painter as dynamic).tileImage as ui.Image?;
          }
        }
      }
      expect(decoded, isNotNull);
      expect(decoded!.width, 64);
      expect(decoded.height, 256);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('identical mounted pattern wallpapers share decoded pixels', (
    tester,
  ) async {
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512"><path fill="#ffffff" d="M0 0h256v512H0z"/></svg>';
    Widget wallpaper() => const SizedBox(
      width: 128,
      height: 128,
      child: TelegramPatternWallpaper(
        fills: [Colors.blue, Colors.green],
        inverted: false,
        intensity: 50,
        brightness: Brightness.light,
        svg: svg,
        compact: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: Row(children: [wallpaper(), wallpaper()])),
    );
    List<ui.Image> images() => [
      for (final paint in tester.widgetList<CustomPaint>(
        find.byType(CustomPaint),
      ))
        if (paint.painter.runtimeType.toString() ==
            'WallpaperCompositorPainter')
          if ((paint.painter as dynamic).tileImage case final ui.Image image)
            image,
    ];
    for (var attempt = 0; attempt < 100 && images().length != 2; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    final frames = images();
    expect(frames, hasLength(2));
    expect(frames[0].isCloneOf(frames[1]), true);
    await tester.pumpWidget(MaterialApp(home: wallpaper()));
    await tester.pump();
    final survivor = images();
    expect(survivor, hasLength(1));
    expect(survivor.single.debugDisposed, false);
    await tester.pumpWidget(const SizedBox());
  });
}
