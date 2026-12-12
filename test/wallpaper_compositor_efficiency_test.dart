import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/chat_wallpaper.dart';
import 'package:navo/theme/td_background_preview.dart';
import 'package:navo/theme/wallpaper_render_math.dart';

class _PaintCounts implements Canvas {
  int layers = 0;
  int imageDraws = 0;
  int patternRects = 0;
  @override
  void drawRect(Rect rect, Paint paint) {
    if (paint.shader is ui.ImageShader) patternRects++;
  }

  @override
  void saveLayer(Rect? bounds, Paint paint) => layers++;
  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) =>
      imageDraws++;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<ui.Image> _render(CustomPainter painter, Size size) async {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), size);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(size.width.toInt(), size.height.toInt());
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> _reference(
  Color base,
  ui.Image tile,
  double opacity, {
  bool inverted = false,
  bool tiled = false,
  bool seamless = false,
  ui.Image? fill,
  Color? tint,
  Size? viewport,
}) async {
  final size = viewport ?? (tiled ? const Size(48, 16) : const Size(16, 16));
  final rect = Offset.zero & size;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  void drawBase() {
    if (fill == null) {
      canvas.drawRect(rect, Paint()..color = base);
    } else {
      final scale = math.max(
        size.width / fill.width,
        size.height / fill.height,
      );
      final destination = Alignment.center.inscribe(
        Size(fill.width * scale, fill.height * scale),
        rect,
      );
      canvas.drawImageRect(
        fill,
        Rect.fromLTWH(0, 0, fill.width.toDouble(), fill.height.toDouble()),
        destination,
        Paint()..filterQuality = FilterQuality.low,
      );
    }
  }

  if (inverted) {
    canvas.drawRect(rect, Paint()..color = Colors.black);
    canvas.saveLayer(
      rect,
      Paint()..color = Colors.white.withValues(alpha: opacity),
    );
    drawBase();
  } else {
    drawBase();
    canvas.saveLayer(rect, Paint());
    drawBase();
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.softLight
        ..color = (tint ?? patternTintColor([base.toARGB32()])).withValues(
          alpha: opacity,
        ),
    );
  }
  final src = Rect.fromLTWH(
    0,
    0,
    tile.width.toDouble(),
    tile.height.toDouble(),
  );
  final mask = Paint()
    ..blendMode = BlendMode.dstIn
    ..filterQuality = FilterQuality.medium;
  if (tiled) {
    final layout = tiledPatternLayout(size, tile.width / tile.height);
    if (seamless) {
      final matrix = Matrix4.identity()
        ..translateByDouble(layout.xshift, 0, 0, 1)
        ..scaleByDouble(
          layout.tileW / tile.width,
          layout.tileH / tile.height,
          1,
          1,
        );
      final shader = ui.ImageShader(
        tile,
        TileMode.repeated,
        TileMode.clamp,
        Float64List.fromList(matrix.storage),
        filterQuality: FilterQuality.medium,
      );
      canvas.drawRect(rect, mask..shader = shader);
      shader.dispose();
    } else {
      for (var x = 0; x < layout.cols; x++) {
        canvas.drawImageRect(
          tile,
          src,
          Rect.fromLTWH(
            layout.xshift + x * layout.tileW,
            0,
            layout.tileW,
            layout.tileH,
          ),
          mask,
        );
      }
    }
  } else {
    canvas.drawImageRect(tile, src, rect, mask);
  }
  canvas.restore();
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(size.width.toInt(), size.height.toInt());
  } finally {
    picture.dispose();
  }
}

void main() {
  for (final tiled in [false, true]) {
    for (final inverted in [false, true]) {
      for (final base in [
        const Color(0xff203040),
        const Color(0xffb0c0d0),
        const Color(0x80203040),
      ]) {
        if (inverted && base.a < 1) continue;
        for (final intensity in [16, 50, 100]) {
          testWidgets(
            'pattern preserves pixels and expected layer count inverted=$inverted tiled=$tiled $base/$intensity',
            (tester) async {
              const svg =
                  '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><path fill="#ff0000" fill-opacity="0.25" d="M0 0h4v16H0z"/><path fill="#00ff00" fill-opacity="0.5" d="M4 0h4v16H4z"/><path fill="#0000ff" d="M8 0h4v16H8z"/></svg>';
              await tester.pumpWidget(
                MaterialApp(
                  home: SizedBox(
                    width: 16,
                    height: 16,
                    child: TelegramPatternWallpaper(
                      fills: inverted ? [base, base, base] : [base],
                      inverted: inverted,
                      intensity: intensity,
                      brightness: inverted ? Brightness.dark : Brightness.light,
                      svg: svg,
                      compact: !tiled,
                    ),
                  ),
                ),
              );
              CustomPainter? painter;
              ui.Image? tile;
              for (
                var attempt = 0;
                attempt < 100 &&
                    (tile == null ||
                        (inverted && (painter as dynamic).fillImage == null));
                attempt++
              ) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 10)),
                );
                await tester.pump();
                for (final paint in tester.widgetList<CustomPaint>(
                  find.byType(CustomPaint),
                )) {
                  if (paint.painter.runtimeType.toString() ==
                      'WallpaperCompositorPainter') {
                    painter = paint.painter;
                    tile = (painter as dynamic).tileImage as ui.Image?;
                  }
                }
              }
              expect(tile, isNotNull);
              await tester.runAsync(() async {
                final actual = await _render(
                  painter!,
                  tiled ? const Size(48, 16) : const Size(16, 16),
                );
                final expected = await _reference(
                  base,
                  tile!,
                  intensity / 100,
                  inverted: inverted,
                  tiled: tiled,
                );
                final a = (await actual.toByteData())!.buffer.asUint8List();
                final b = (await expected.toByteData())!.buffer.asUint8List();
                var maxDifference = 0;
                for (var i = 0; i < a.length; i++) {
                  final d = (a[i] - b[i]).abs();
                  if (d > maxDifference) maxDifference = d;
                }
                actual.dispose();
                expected.dispose();
                expect(maxDifference, lessThanOrEqualTo(2));
              });
              final counts = _PaintCounts();
              painter!.paint(counts, const Size(16, 16));
              expect(counts.layers, base.a == 1 ? 0 : 1);
              if (tiled) expect(counts.patternRects, 1);
              await tester.pumpWidget(const SizedBox());
            },
          );
        }
      }
    }
  }
  testWidgets(
    'inverted fill without a mask preserves intensity and opaque output',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: TelegramPatternWallpaper(
            fills: [Color(0xff808080), Color(0xff808080), Color(0xff808080)],
            inverted: true,
            intensity: 50,
            brightness: Brightness.dark,
          ),
        ),
      );
      CustomPainter? painter;
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
        for (final paint in paints) {
          if (paint.painter.runtimeType.toString() ==
              'WallpaperCompositorPainter') {
            painter = paint.painter;
          }
        }
        if (painter != null && (painter as dynamic).fillImage != null) break;
      }
      expect((painter as dynamic).fillImage, isNotNull);
      await tester.runAsync(() async {
        final image = await _render(painter!, const Size(16, 16));
        final bytes = (await image.toByteData())!;
        image.dispose();
        expect(bytes.getUint8(0), closeTo(64, 1));
        expect(bytes.getUint8(3), 255);
      });
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final brightness in Brightness.values) {
    testWidgets(
      'bundled official default/$brightness matches seamless reference at 640x360',
      (tester) async {
        final wallpaper = ChatWallpapers.byId(ChatWallpapers.officialDefault);
        await tester.pumpWidget(
          MaterialApp(
            home: BuiltinWallpaperFill(
              wallpaper: wallpaper,
              brightness: brightness,
              targetSize: const Size(640, 360),
            ),
          ),
        );
        CustomPainter? painter;
        ui.Image? tile;
        ui.Image? fill;
        for (
          var attempt = 0;
          attempt < 200 && (tile == null || fill == null);
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
          for (final paint in tester.widgetList<CustomPaint>(
            find.byType(CustomPaint),
          )) {
            if (paint.painter.runtimeType.toString() ==
                'WallpaperCompositorPainter') {
              painter = paint.painter;
              tile = (painter as dynamic).tileImage as ui.Image?;
              fill = (painter as dynamic).fillImage as ui.Image?;
            }
          }
        }
        expect(tile, isNotNull);
        expect(fill, isNotNull);
        await tester.runAsync(() async {
          final actual = await _render(painter!, const Size(640, 360));
          final expected = await _reference(
            Colors.black,
            tile!,
            1,
            fill: fill,
            tint: patternTintColor(
              wallpaper.colorsFor(brightness).map((c) => c.toARGB32()).toList(),
            ),
            tiled: true,
            seamless: true,
            viewport: const Size(640, 360),
          );
          final a = (await actual.toByteData())!.buffer.asUint8List();
          final b = (await expected.toByteData())!.buffer.asUint8List();
          var maximum = 0;
          for (var i = 0; i < a.length; i++) {
            maximum = math.max(maximum, (a[i] - b[i]).abs());
          }
          final directory = await Directory(
            '/tmp/navo-wallpaper-parity',
          ).create(recursive: true);
          await File(
            '${directory.path}/${brightness.name}-optimized.png',
          ).writeAsBytes(
            (await actual.toByteData(
              format: ui.ImageByteFormat.png,
            ))!.buffer.asUint8List(),
          );
          await File(
            '${directory.path}/${brightness.name}-reference.png',
          ).writeAsBytes(
            (await expected.toByteData(
              format: ui.ImageByteFormat.png,
            ))!.buffer.asUint8List(),
          );
          actual.dispose();
          expected.dispose();
          expect(maximum, lessThanOrEqualTo(2));
        });
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final brightness in Brightness.values) {
    for (final id in [
      ChatWallpapers.gradient,
      ChatWallpapers.aurora,
      ChatWallpapers.dusk,
      ChatWallpapers.mist,
    ]) {
      testWidgets(
        'builtin $id/$brightness draws without bitmap or offscreen layer',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: BuiltinWallpaperFill(
                wallpaper: ChatWallpapers.byId(id),
                brightness: brightness,
              ),
            ),
          );
          final counts = _PaintCounts();
          final paint = tester.widget<CustomPaint>(
            find.byWidgetPredicate(
              (w) =>
                  w is CustomPaint &&
                  w.painter.runtimeType.toString() == '_BuiltinPaintPainter',
            ),
          );
          paint.painter!.paint(counts, const Size(1200, 800));
          expect(counts.layers, 0);
          expect(counts.imageDraws, 0);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
