import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:navo/theme/background_store.dart';
import 'package:navo/theme/chat_wallpaper.dart';
import 'package:navo/theme/td_background_preview.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/theme/wallpaper_image_codec.dart';
import 'package:navo/theme/wallpaper_render_math.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/sensors/method'),
          (_) async => null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(
            'dev.fluttercommunity.plus/sensors/accelerometer',
          ),
          (_) async => null,
        );
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SVG tile rasterization keeps its alpha and bounds', (
    tester,
  ) async {
    await tester.runAsync(() async {
      const svg =
          '<svg xmlns="http://www.w3.org/2000/svg" width="80" height="40">'
          '<rect width="40" height="40" fill="white" fill-opacity="0.5"/>'
          '</svg>';
      final tile = (await BackgroundPatternCodec.rasterizeSvg(
        svg,
        maxEdge: 20,
      ))!;
      try {
        expect((tile.width, tile.height), (20, 10));
        final pixels = (await tile.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int alphaAt(int x, int y) =>
            pixels.getUint8((y * tile.width + x) * 4 + 3);
        expect(alphaAt(4, 5), closeTo(128, 1));
        expect(alphaAt(15, 5), 0);
      } finally {
        tile.dispose();
      }
    });
  });

  group('effectivePatternIntensity', () {
    test('positive intensity stays positive', () {
      expect(
        effectivePatternIntensity(
          intensity: 50,
          isInverted: false,
          isDark: true,
        ),
        50,
      );
      expect(
        effectivePatternIntensity(
          intensity: 100,
          isInverted: false,
          isDark: true,
        ),
        100,
      );
    });

    test('is_inverted maps to negative in dark mode, never -0', () {
      expect(
        effectivePatternIntensity(
          intensity: 50,
          isInverted: true,
          isDark: true,
        ),
        -50,
      );
      expect(
        effectivePatternIntensity(
          intensity: 100,
          isInverted: true,
          isDark: true,
        ),
        -100,
      );
      // intensity 0 is normalized to the server default 50 (a 0-intensity
      // pattern would render as an invisible/black void).
      expect(
        effectivePatternIntensity(intensity: 0, isInverted: true, isDark: true),
        -50,
      );
      expect(
        effectivePatternIntensity(
          intensity: 0,
          isInverted: false,
          isDark: true,
        ),
        50,
      );
      expect(
        effectivePatternIntensity(
          intensity: 0,
          isInverted: false,
          isDark: false,
        ),
        50,
      );
    });

    test(
      'light theme flips inverted to positive (official getThemeIntensity)',
      () {
        expect(
          effectivePatternIntensity(
            intensity: 50,
            isInverted: true,
            isDark: false,
          ),
          50,
        );
        expect(
          effectivePatternIntensity(
            intensity: 100,
            isInverted: true,
            isDark: false,
          ),
          100,
        );
      },
    );

    test(
      'accepts signed editor intensity (-100..100, negative = inverted)',
      () {
        expect(
          effectivePatternIntensity(
            intensity: -50,
            isInverted: true,
            isDark: true,
          ),
          -50,
        );
        expect(
          effectivePatternIntensity(
            intensity: -50,
            isInverted: true,
            isDark: false,
          ),
          50,
        );
        // Negative without the flag still means inverted.
        expect(
          effectivePatternIntensity(
            intensity: -40,
            isInverted: false,
            isDark: true,
          ),
          -40,
        );
        expect(
          effectivePatternIntensity(
            intensity: -40,
            isInverted: false,
            isDark: false,
          ),
          40,
        );
        // Out-of-range clamps to ±100.
        expect(
          effectivePatternIntensity(
            intensity: 150,
            isInverted: false,
            isDark: true,
          ),
          100,
        );
        expect(
          effectivePatternIntensity(
            intensity: -150,
            isInverted: false,
            isDark: true,
          ),
          -100,
        );
      },
    );
  });

  group('patternTintColor', () {
    test('official light palette -> black tint', () {
      const light = [0xFFDBDDBB, 0xFF6BA587, 0xFFD5D88D, 0xFF88B884];
      expect(patternTintIsDark(light), isFalse);
      expect(patternTintColor(light), const Color(0xFF000000));
    });

    test('official dark palette -> white tint', () {
      const dark = [0xFF1E3557, 0xFF151A36, 0xFF1C4352, 0xFF2A4541];
      expect(patternTintIsDark(dark), isTrue);
      expect(patternTintColor(dark), const Color(0xFFFFFFFF));
    });

    test('pure black -> dark', () {
      expect(patternTintIsDark(const [0xFF000000]), isTrue);
      expect(patternTintIsDark(const [0xFF505050]), isFalse);
    });
  });

  group('gradientPhaseAndProgress', () {
    test('starts at phase 0 with progress 1', () {
      final f = gradientPhaseAndProgress(0);
      expect(f.phase, 0);
      expect(f.progress, 1.0);
    });

    test('mid phase interpolates 1->0', () {
      final f = gradientPhaseAndProgress(1 / 16);
      expect(f.phase, 0);
      expect(f.progress, closeTo(0.5, 1e-9));
    });

    test('phase boundary rolls into next phase', () {
      final f = gradientPhaseAndProgress(1 / 8);
      expect(f.phase, 1);
      expect(f.progress, closeTo(1.0, 1e-9));
    });

    test('wraps at the end of the cycle', () {
      final f = gradientPhaseAndProgress(0.999);
      expect(f.phase, 7);
      expect(f.progress, lessThan(0.01));
      final wrapped = gradientPhaseAndProgress(1.0);
      expect(wrapped.phase, 0);
      expect(wrapped.progress, closeTo(1.0, 1e-9));
    });
  });

  group('softLightChannel', () {
    test('black source squares the backdrop', () {
      expect(softLightChannel(0, 0.5), closeTo(0.25, 1e-9));
      expect(softLightChannel(0, 1.0), closeTo(1.0, 1e-9));
    });

    test('white source matches official g branch', () {
      // cb <= 0.25: g = (16cb²+4cb)(cb-1)+7cb
      expect(softLightChannel(1, 0.25), closeTo(0.5, 1e-9));
      // cb > 0.25: g = sqrt(cb) - cb
      final g = math.sqrt(0.5) - 0.5;
      expect(softLightChannel(1, 0.5), closeTo(0.5 + g, 1e-9));
    });

    test('neutral source is identity', () {
      expect(softLightChannel(0.5, 0.37), closeTo(0.37, 1e-9));
    });
  });

  group('freeform gradient pixels', () {
    const colors = [0xFF6BA587, 0xFFD5D88D, 0xFF88B884];

    test('progress 0 at phase P equals progress 1 at phase P+1', () {
      final a = FreeformGradientCodec.renderPixelsForTesting(
        argb: colors,
        width: 60,
        height: 80,
        phase: 0,
        progress: 0,
      );
      final b = FreeformGradientCodec.renderPixelsForTesting(
        argb: colors,
        width: 60,
        height: 80,
        phase: 1,
        progress: 1,
      );
      expect(a, equals(b));
    });

    test('3 colors vs 4 colors with transparent fourth', () {
      final three = FreeformGradientCodec.renderPixelsForTesting(
        argb: colors,
        width: 20,
        height: 20,
      );
      final four = FreeformGradientCodec.renderPixelsForTesting(
        argb: [...colors, 0x00000000],
        width: 20,
        height: 20,
      );
      expect(three, equals(four));
    });

    testWidgets('render cache is bounded and callers own returned frames', (
      tester,
    ) async {
      FreeformGradientCodec.clearForTesting();
      const palette = [Color(0xFF6BA587), Color(0xFFD5D88D), Color(0xFF88B884)];

      // Each distinct phase produces a cache key. Disposing each returned
      // image must not affect the cache-owned canonical frame, and the LRU
      // must dispose the oldest canonical frame once it reaches its cap.
      await tester.runAsync(() async {
        for (
          var phase = 0;
          phase < FreeformGradientCodec.maxCachedImagesForTesting + 8;
          phase++
        ) {
          final frame = await FreeformGradientCodec.render(
            colors: palette,
            width: 2,
            height: 2,
            phase: phase,
          );
          frame?.dispose();
        }
      });

      expect(
        FreeformGradientCodec.cachedImageCountForTesting,
        FreeformGradientCodec.maxCachedImagesForTesting,
      );
      FreeformGradientCodec.clearForTesting();
      expect(FreeformGradientCodec.cachedImageCountForTesting, 0);
    });
  });

  group('stack blur', () {
    test('uniform image is unchanged', () {
      final src = img.Image(width: 9, height: 9, numChannels: 4);
      img.fill(src, color: img.ColorRgb8(123, 200, 40));
      final out = WallpaperImageCodec.stackBlurForTesting(src, 12);
      for (var y = 0; y < out.height; y++) {
        for (var x = 0; x < out.width; x++) {
          final p = out.getPixel(x, y);
          expect(p.r, 123);
          expect(p.g, 200);
          expect(p.b, 40);
        }
      }
    });

    test('16-bit source is normalized for the 8-bit blur buffers', () {
      final src = img.Image(
        width: 3,
        height: 3,
        numChannels: 4,
        format: img.Format.uint16,
      );
      for (final pixel in src) {
        pixel.setRgba(65535, 32768, 0, 65535);
      }
      final pixel = WallpaperImageCodec.stackBlurForTesting(
        src,
        2,
      ).getPixel(1, 1);
      expect(pixel.r, 255);
      expect(pixel.g, inInclusiveRange(127, 128));
      expect(pixel.b, 0);
      expect(pixel.a, 255);
    });

    test('radius < 1 is identity', () {
      final src = img.Image(width: 4, height: 4, numChannels: 4);
      img.fill(src, color: img.ColorRgb8(10, 20, 30));
      final out = WallpaperImageCodec.stackBlurForTesting(src, 0);
      expect(out.getPixel(1, 1).r, 10);
    });

    test('single white pixel spreads with radius 1 weights', () {
      final src = img.Image(width: 5, height: 5, numChannels: 4);
      src.setPixelRgb(2, 2, 255, 255, 255);
      final out = WallpaperImageCodec.stackBlurForTesting(src, 1);
      // [1,2,1]/4 weights per axis: center 63-64, cardinal neighbor ~31-32.
      final center = out.getPixel(2, 2).r.toInt();
      final adjacent = out.getPixel(1, 2).r.toInt();
      expect(center, inInclusiveRange(63, 64));
      expect(adjacent, inInclusiveRange(31, 32));
      expect(out.getPixel(0, 0).r, 0);
    });
  });

  group('TdBackground.isMoving parsing', () {
    test('backgroundTypeWallpaper parses is_moving/is_blurred', () {
      final bg = TdBackground.fromJson({
        '@type': 'background',
        'id': '123',
        'name': 'Photo',
        'is_dark': false,
        'is_default': false,
        'document': {
          'document': {'id': 7},
          'thumbnail': {
            'file': {'id': 8},
          },
        },
        'type': {
          '@type': 'backgroundTypeWallpaper',
          'is_blurred': true,
          'is_moving': true,
        },
      })!;
      expect(bg.isBlurred, isTrue);
      expect(bg.isMoving, isTrue);
      expect(bg.documentFileId, 7);
      expect(bg.thumbnailFileId, 8);
    });

    test('backgroundTypePattern parses is_moving/intensity/inverted', () {
      final bg = TdBackground.fromJson({
        '@type': 'background',
        'id': 456,
        'name': 'Pattern',
        'is_dark': true,
        'is_default': false,
        'type': {
          '@type': 'backgroundTypePattern',
          'fill': {
            '@type': 'backgroundFillFreeformGradient',
            'colors': [0xFF111111, 0xFF222222, 0xFF333333],
          },
          'intensity': 70,
          'is_inverted': true,
          'is_moving': true,
        },
      })!;
      expect(bg.isPattern, isTrue);
      expect(bg.intensity, 70);
      expect(bg.isInverted, isTrue);
      expect(bg.isMoving, isTrue);
      expect(bg.fills, [0xFF111111, 0xFF222222, 0xFF333333]);
    });

    test('missing fields default to false', () {
      final bg = TdBackground.fromJson({
        '@type': 'background',
        'id': 1,
        'name': '',
        'is_dark': false,
        'is_default': false,
        'type': {
          '@type': 'backgroundTypeFill',
          'fill': {'@type': 'backgroundFillSolid', 'color': 0xFF000000},
        },
      })!;
      expect(bg.isMoving, isFalse);
      expect(bg.isInverted, isFalse);
      expect(bg.isPattern, isFalse);
    });
  });

  group('BackgroundStore.inputTypeFor', () {
    TdBackground patternBg({bool inverted = false, bool moving = false}) {
      return TdBackground(
        id: 1,
        name: 'p',
        isDark: false,
        isDefault: false,
        type: 'backgroundTypePattern',
        fills: [0xFF111111, 0xFF222222, 0xFF333333],
        isPattern: true,
        isInverted: inverted,
        isMoving: moving,
        intensity: 60,
      );
    }

    test('pattern payload carries is_inverted and is_moving', () {
      final payload = BackgroundStore.inputTypeFor(
        patternBg(inverted: true, moving: true),
      )!;
      expect(payload['@type'], 'backgroundTypePattern');
      expect(payload['intensity'], 60);
      expect(payload['is_inverted'], isTrue);
      expect(payload['is_moving'], isTrue);
      expect(payload['fill']['@type'], 'backgroundFillFreeformGradient');
    });

    test('wallpaper payload carries is_moving and blur', () {
      final bg = TdBackground(
        id: 2,
        name: 'w',
        isDark: false,
        isDefault: false,
        type: 'backgroundTypeWallpaper',
        isBlurred: true,
        isMoving: false,
      );
      final payload = BackgroundStore.inputTypeFor(bg, isMoving: true)!;
      expect(payload['@type'], 'backgroundTypeWallpaper');
      expect(payload['is_blurred'], isTrue);
      expect(payload['is_moving'], isTrue);
    });
  });

  group('compositor canvas math', () {
    testWidgets(
      'positive intensity ops match mix(gradient, softLight, alpha)',
      (tester) async {
        await tester.runAsync(() async {
          const w = 8, h = 8;
          final gradient = await _solidImage(w, h, const Color(0xFF808080));
          final pattern = await _solidImage(
            w,
            h,
            const Color(0xFFFFFFFF).withValues(alpha: 0.5),
          );
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());

          canvas.drawImageRect(
            gradient,
            Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
            rect,
            Paint(),
          );
          canvas.saveLayer(rect, Paint());
          canvas.drawImageRect(
            gradient,
            Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
            rect,
            Paint(),
          );
          // softLight(gradient, black @ 100%): cb² → 64
          canvas.drawRect(
            rect,
            Paint()
              ..blendMode = BlendMode.softLight
              ..color = const Color(0xFF000000),
          );
          // pattern alpha mask (dstIn)
          canvas.drawImageRect(
            pattern,
            Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
            rect,
            Paint()..blendMode = BlendMode.dstIn,
          );
          canvas.restore();

          final image = await recorder.endRecording().toImage(w, h);
          final bytes = (await image.toByteData())!;
          // mix(128, 64, 0.5) = 96
          expect(bytes.getUint8(0), 96);
          image.dispose();
          gradient.dispose();
          pattern.dispose();
        });
      },
    );

    testWidgets('negative intensity ops match gradient * pattern.a * alpha', (
      tester,
    ) async {
      await tester.runAsync(() async {
        const w = 8, h = 8;
        final gradient = await _solidImage(w, h, const Color(0xFF808080));
        final pattern = await _solidImage(
          w,
          h,
          const Color(0xFFFFFFFF).withValues(alpha: 0.5),
        );
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());

        canvas.drawRect(rect, Paint()..color = const Color(0xFF000000));
        canvas.saveLayer(
          rect,
          Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.5),
        );
        canvas.drawImageRect(
          gradient,
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          rect,
          Paint(),
        );
        canvas.drawImageRect(
          pattern,
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          rect,
          Paint()..blendMode = BlendMode.dstIn,
        );
        canvas.restore();

        final image = await recorder.endRecording().toImage(w, h);
        final bytes = (await image.toByteData())!;
        // 128 * 0.5 (pattern.a) * 0.5 (intensity) = 32
        expect(bytes.getUint8(0), 32);
        image.dispose();
        gradient.dispose();
        pattern.dispose();
      });
    });
  });

  group('tiledPatternLayout', () {
    // Official pattern docs are portrait designs (aspect ≈ 1440/2960 ≈ 0.4865).
    const phoneAspect = 1440 / 2960;

    test('phone portrait: single centered column', () {
      final l = tiledPatternLayout(const Size(390, 844), phoneAspect);
      expect(l.tileH, closeTo(844, 1e-9));
      expect(l.tileW, closeTo(844 * phoneAspect, 1e-9));
      expect(l.cols, 1);
      // tile wider than area → centered crop (cover-equivalent)
      expect(l.xshift, closeTo((390 - l.tileW) / 2, 1e-9));
    });

    test('wide desktop window: odd columns, centered', () {
      final l = tiledPatternLayout(const Size(1200, 800), phoneAspect);
      expect(l.tileH, closeTo(800, 1e-9));
      expect(l.tileW, closeTo(800 * phoneAspect, 1e-9));
      // ceil(1200/389)=4 → forced odd → 5 columns
      expect(l.cols, 5);
      expect(l.xshift, closeTo((1200 - 5 * l.tileW) / 2, 1e-9));
      expect(l.xshift, isNegative); // 5×389 > 1200 → overhang both sides
    });

    test('even column count is forced odd (+1)', () {
      final l = tiledPatternLayout(const Size(800, 800), 1.0);
      // ceil(800/800)=1 → odd already
      expect(l.cols, 1);
      final l2 = tiledPatternLayout(const Size(1600, 800), 1.0);
      // ceil(1600/800)=2 → forced odd → 3
      expect(l2.cols, 3);
    });

    test('degenerate area returns single column', () {
      final l = tiledPatternLayout(const Size(0, 0), 0.5);
      expect(l.cols, 1);
      expect(l.xshift, 0);
    });
  });

  group('pattern decode target', () {
    test('non-compact decodes at drawn size × dpr, capped', () {
      double target(Size? size, double dpr) {
        final target = size;
        return target == null
            ? math.min(kWallpaperPatternMaxEdge, 512 * dpr)
            : math.min(
                kWallpaperPatternMaxEdge,
                math.max(target.width, target.height) * dpr,
              );
      }

      expect(target(const Size(390, 844), 1), closeTo(844, 1e-9));
      expect(target(const Size(390, 844), 2.75), closeTo(2321, 1e-9));
      expect(target(const Size(1200, 800), 2), closeTo(2400, 1e-9));
      expect(
        target(const Size(2560, 1440), 2),
        closeTo(kWallpaperPatternMaxEdge, 1e-9),
      ); // capped
      expect(target(null, 2), closeTo(1024, 1e-9));
    });
  });

  group('inlineSvgStyleClasses', () {
    test('inlines single class rule onto path', () {
      const svg =
          '<svg><style>.st0{fill:none;stroke:#000000;stroke-width:3.5;}</style>'
          '<path class="st0" d="M0,0L1,1"/></svg>';
      final out = BackgroundPatternCodec.inlineSvgStyleClasses(svg);
      expect(
        out,
        contains('style="fill:none;stroke:#000000;stroke-width:3.5;"'),
      );
      expect(out, isNot(contains('class="st0"')));
    });

    test('merges multiple classes and keeps inline style precedence', () {
      const svg =
          '<style>.a{fill:none}.b{stroke:#000}</style>'
          '<path class="a b" style="fill:red" d="M0,0"/>';
      final out = BackgroundPatternCodec.inlineSvgStyleClasses(svg);
      expect(out, contains('style="fill:none;stroke:#000;fill:red"'));
      expect(out, isNot(contains('class=')));
    });

    test('applies to groups and leaves unknown classes untouched', () {
      const svg =
          '<style>.g1{stroke:#111;fill:none}</style>'
          '<g class="g1"><path d="M0,0"/></g><path class="unknown" d="M1,1"/>';
      final out = BackgroundPatternCodec.inlineSvgStyleClasses(svg);
      expect(out, contains('<g style="stroke:#111;fill:none">'));
      expect(out, contains('class="unknown"'));
    });

    test('no style block -> unchanged', () {
      const svg = '<svg><path d="M0,0"/></svg>';
      expect(BackgroundPatternCodec.inlineSvgStyleClasses(svg), svg);
    });
  });

  group('builtin default wallpaper', () {
    test('default id is the official default with the pattern asset', () {
      expect(ChatWallpapers.defaultId, ChatWallpapers.officialDefault);
      final w = ChatWallpapers.byId(ChatWallpapers.defaultId);
      expect(w.patternAsset, 'assets/wallpapers/default_pattern.tgv');
      expect(w.lightColors?.length, 4);
      expect(w.darkColors?.length, 4);
      expect(w.isPaintBased, isFalse);
    });

    test('restored builtins are paint-based and ordered after the default', () {
      final ids = ChatWallpapers.all.map((w) => w.id).toList();
      expect(ids.first, ChatWallpapers.officialDefault);
      for (final id in [
        ChatWallpapers.gradient,
        ChatWallpapers.aurora,
        ChatWallpapers.dusk,
        ChatWallpapers.mist,
      ]) {
        expect(ChatWallpapers.byId(id).isPaintBased, isTrue);
      }
    });

    testWidgets('bundled default pattern decodes as SVG', (tester) async {
      await tester.runAsync(() async {
        final data = await rootBundle.load(
          'assets/wallpapers/default_pattern.tgv',
        );
        final svg = BackgroundPatternCodec.decodeSvgText(
          data.buffer.asUint8List(),
        );
        expect(svg, isNotNull);
        expect(svg, contains('<svg'));
      });
    });

    testWidgets('BuiltinWallpaperFill renders without error', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          BuiltinWallpaperFill(
            wallpaper: ChatWallpapers.byId(ChatWallpapers.defaultId),
            brightness: Brightness.light,
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });
    });
  });

  group('BackgroundStore.visibleForTheme', () {
    TdBackground bg({required int id, required bool inverted}) => TdBackground(
      id: id,
      name: 'b$id',
      isDark: false,
      isDefault: false,
      isPattern: true,
      isInverted: inverted,
      fills: const [0xFF111111],
    );

    final items = [
      bg(id: 1, inverted: false),
      bg(id: 2, inverted: true),
      bg(id: 3, inverted: false),
    ];

    test('light theme hides inverted wallpapers', () {
      final visible = BackgroundStore.visibleForTheme(
        items,
        forDarkTheme: false,
      );
      expect(visible.map((b) => b.id), [1, 3]);
    });

    test('dark theme keeps all wallpapers', () {
      final visible = BackgroundStore.visibleForTheme(
        items,
        forDarkTheme: true,
      );
      expect(visible.length, 3);
    });
  });

  group('EmbeddedWallpaperScope', () {
    testWidgets('suppressed layer skips backdrop but keeps BackdropGroup', (
      tester,
    ) async {
      // 命中作用域后提前返回，不依赖 ThemeController 也能渲染。
      await tester.pumpWidget(
        const MaterialApp(
          home: EmbeddedWallpaperScope(
            showWallpaper: false,
            child: ChatWallpaperLayer(child: Text('content')),
          ),
        ),
      );
      expect(find.byType(BackdropGroup), findsOneWidget);
      expect(find.text('content'), findsOneWidget);
      expect(find.byType(BuiltinWallpaperFill), findsNothing);
    });

    testWidgets('forceBackdrop paints even inside a suppressed scope', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: const MaterialApp(
            home: EmbeddedWallpaperScope(
              showWallpaper: false,
              child: ChatWallpaperLayer(
                forceBackdrop: true,
                child: Text('content'),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(BuiltinWallpaperFill), findsWidgets);
      expect(find.text('content'), findsOneWidget);
    });
  });

  testWidgets('wallpaper and foreground retain paint independently', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance())
      ..useBuiltinWallpaper(ChatWallpapers.gradient);
    final frame = ValueNotifier<Color>(Colors.black);
    addTearDown(theme.dispose);
    addTearDown(frame.dispose);
    const foreground = ValueKey('foreground-frame');

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: ChatWallpaperLayer(
            child: Align(
              alignment: Alignment.topCenter,
              child: ValueListenableBuilder<Color>(
                valueListenable: frame,
                builder: (_, color, _) => SizedBox.square(
                  dimension: 80,
                  child: ColoredBox(key: foreground, color: color),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final wallpaper = find.byType(BuiltinWallpaperFill);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find
          .ancestor(of: wallpaper, matching: find.byType(RepaintBoundary))
          .first,
    );
    final foregroundFinder = find.byKey(foreground);
    final foregroundState = tester.element(foregroundFinder);
    final foregroundBoundary = tester.renderObject<RenderRepaintBoundary>(
      find
          .ancestor(
            of: foregroundFinder,
            matching: find.byType(RepaintBoundary),
          )
          .first,
    );
    expect(foregroundBoundary, isNot(same(boundary)));
    final wallpaperPicture = boundary.debugLayer!.firstChild;
    expect(wallpaperPicture, isA<PictureLayer>());

    for (final color in [Colors.white, Colors.blue, Colors.black]) {
      frame.value = color;
      await tester.pump();
      expect(tester.widget<ColoredBox>(find.byKey(foreground)).color, color);
    }
    expect(boundary.debugLayer!.firstChild, same(wallpaperPicture));

    final foregroundPicture = foregroundBoundary.debugLayer!.firstChild;
    expect(foregroundPicture, isA<PictureLayer>());
    theme.useBuiltinWallpaper(ChatWallpapers.dusk);
    await tester.pumpAndSettle();
    expect(
      tester.widget<BuiltinWallpaperFill>(wallpaper).wallpaper.id,
      ChatWallpapers.dusk,
    );
    expect(tester.element(foregroundFinder), same(foregroundState));
    expect(foregroundBoundary.debugLayer!.firstChild, same(foregroundPicture));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'thumbnail paint is retained when its selection overlay changes',
    (tester) async {
      final selected = ValueNotifier<bool>(false);
      addTearDown(selected.dispose);
      const badge = ValueKey('wallpaper-selection');
      final background = TdBackground(
        id: 4,
        name: 'gradient preview',
        isDark: false,
        isDefault: false,
        type: 'backgroundTypeFill',
        fills: const [0xff2467ad, 0xffaa3322],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.square(
              dimension: 120,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TdBackgroundPreview(background: background, compact: true),
                  ValueListenableBuilder<bool>(
                    valueListenable: selected,
                    builder: (_, value, _) => Align(
                      alignment: Alignment.bottomRight,
                      child: Text(value ? 'Selected' : 'Available', key: badge),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.descendant(
          of: find.byType(TdBackgroundPreview),
          matching: find.byType(RepaintBoundary),
        ),
      );
      boundary.debugResetMetrics();
      selected.value = true;
      await tester.pump();
      expect(find.text('Selected'), findsOneWidget);
      expect(boundary.debugAsymmetricPaintCount, greaterThan(0));
      expect(boundary.debugSymmetricPaintCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'global wallpaper changes leave the active chat override intact',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance())
        ..useBuiltinWallpaper(ChatWallpapers.gradient);
      addTearDown(theme.dispose);
      const color = Color(0xff2467ad);
      final override = TdBackground(
        id: 5,
        name: 'chat override',
        isDark: false,
        isDefault: false,
        type: 'backgroundTypeFill',
        fills: [color.toARGB32()],
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: ChatWallpaperLayer(serverWallpaper: override),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final solid = find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == color,
      );
      final element = tester.element(solid);
      theme.useBuiltinWallpaper(ChatWallpapers.aurora);
      await tester.pumpAndSettle();
      expect(tester.element(solid), same(element));
      expect(find.byType(BuiltinWallpaperFill), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('wallpaper keeps the last ready backdrop during replacement', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs)..useBuiltinWallpaper('gradient');
    final layerKey = GlobalKey();

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: ChatWallpaperLayer(
            key: layerKey,
            forceBackdrop: true,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(BuiltinWallpaperFill), findsOneWidget);

    // A missing remote/local asset must not expose the placeholder or remove
    // the already rendered gradient while the replacement is unresolved.
    theme.useCustomWallpaper('/path/that/does/not/exist.png');
    await tester.pump();
    expect(find.byType(BuiltinWallpaperFill), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale wallpaper candidates cannot clear the active backdrop', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs)..useBuiltinWallpaper('gradient');
    final layerKey = GlobalKey();

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: ChatWallpaperLayer(
            key: layerKey,
            forceBackdrop: true,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump();

    // Exercise a failed candidate followed by two rapid valid replacements.
    // Late callbacks from the failed/older candidates must not make the
    // shared backdrop stack empty.
    theme.useCustomWallpaper('/missing/wallpaper.png');
    await tester.pump();
    theme.useBuiltinWallpaper('aurora');
    await tester.pump();
    theme.useBuiltinWallpaper('dusk');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(BuiltinWallpaperFill), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<ui.Image> _solidImage(int w, int h, Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = color,
  );
  return recorder.endRecording().toImage(w, h);
}
