import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import '../lib/community_passport/badge_motion.dart';
import '../lib/community_passport/badge_motion_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('A signed cover keeps its query, and unknown effects stay inert', () {
    const url = 'https://example.org/a.png?token=example';
    expect(badgeCover(badgeLook(url, 'coin')), url);
    expect(badgeLook(url, '../arbitrary'), url);
    expect(badgeLook(badgeLook(url, 'sky'), 'original'), url);
  });
  test(
    'All 18 Navo scenes load the same artwork at frames 0, 72 and 179',
    () async {
      final names =
          jsonDecode(
                await rootBundle.loadString('assets/badge_motion/catalog.json'),
              )
              as Map;
      expect(names.length, 18);
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      canvas.drawCircle(
        const ui.Offset(32, 16),
        15,
        ui.Paint()..color = const ui.Color(0xff00ff00),
      );
      final src = await rec.endRecording().toImage(64, 32);
      final sheet = ui.PictureRecorder(), sheetCanvas = ui.Canvas(sheet);
      sheetCanvas.drawColor(const ui.Color(0xff243853), ui.BlendMode.src);
      var idx = 0;
      for (final key in names.keys) {
        expect(names[key], badgeEffects[key]);
        final scene = await badgeComposition(badgeLook('cover.png', key), src);
        expect(scene.duration.inMilliseconds, closeTo(3000, 22));
        final drawable = LottieDrawable(scene);
        for (final frame in [0, 72, 179]) {
          drawable.setProgress(frame / 180);
          sheetCanvas.save();
          sheetCanvas.translate(160.0 * (idx % 6), 160.0 * (idx ~/ 6));
          drawable.draw(sheetCanvas, const ui.Rect.fromLTWH(0, 0, 160, 160));
          sheetCanvas.restore();
          idx++;
        }
      }
      final img = await sheet.endRecording().toImage(960, 1440);
      final pixels = (await img.toByteData())!.buffer.asUint8List();
      for (int i = 0; i < 54; i++) {
        int count = 0;
        for (int y = 0; y < 160; y++)
          for (int x = 0; x < 160; x++) {
            final p = ((y + i ~/ 6 * 160) * 960 + x + i % 6 * 160) * 4;
            if (pixels[p + 1] > 210 && pixels[p] < 110 && pixels[p + 2] < 115)
              count++;
          }
        expect(
          count,
          greaterThan(12),
          reason: 'Missing mark on scene ${i ~/ 3} frame ${i % 3}',
        );
      }
      final dir = Platform.environment['NAVO_MOTION_FIXTURE'];
      if (dir != null)
        File('$dir/frames.png').writeAsBytesSync(
          (await img.toByteData(
            format: ui.ImageByteFormat.png,
          ))!.buffer.asUint8List(),
        );
      img.dispose();
      src.dispose();
    },
  );
}
