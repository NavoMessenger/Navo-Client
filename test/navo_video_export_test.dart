import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/telegram_video_export.dart';

void main() {
  test(
    'note export removes corners, strips metadata and uses one local file',
    () {
      final args = telegramVideoArguments(
        '/file with ; a quote".mov',
        '/out.mp4',
        story: false,
      );
      expect(args[args.indexOf('-i') + 1], '/file with ; a quote".mov');
      expect(
        args,
        containsAll([
          'libx264',
          '-map_metadata',
          '-1',
          '+faststart',
          '-nostdin',
        ]),
      );
      expect(args[args.indexOf('-vf') + 1], contains('geq'));
      expect(args.last, '/out.mp4');
    },
  );
  test(
    'story output uses portrait HEVC, one-second keyframes and bounded duration',
    () {
      final args = telegramVideoArguments('/file.mov', '/out.mp4', story: true);
      expect(args, containsAll(['libx265', '-g', '30', '-t', '60']));
      expect(args[args.indexOf('-vf') + 1], contains('720:1280'));
    },
  );
  test('integration with real encoders and output dimensions', () async {
    final tmp = await Directory.systemTemp.createTemp('navo_video_test');
    addTearDown(() => tmp.delete(recursive: true));
    final input = '${tmp.path}/raw video.mp4';
    final r = await Process.run('ffmpeg', [
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=white:s=960x540:d=0.5',
      input,
    ]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
    for (final story in [true, false]) {
      final output = '${tmp.path}/$story.mp4';
      final export = await Process.run(
        'ffmpeg',
        telegramVideoArguments(input, output, story: story),
      );
      expect(export.exitCode, 0, reason: export.stderr.toString());
      final meta = await Process.run('ffprobe', [
        '-v',
        'error',
        '-show_entries',
        'stream=codec_name,width,height',
        '-of',
        'csv=p=0',
        output,
      ]);
      expect(
        meta.stdout.toString().trim(),
        story ? 'hevc,720,1280' : 'h264,480,480',
      );
      if (!story) {
        final pixels = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-i',
          output,
          '-frames:v',
          '1',
          '-pix_fmt',
          'gray',
          '-f',
          'rawvideo',
          '-',
        ], stdoutEncoding: null);
        final p = pixels.stdout as List<int>;
        expect(p.first, lessThan(16));
        expect(p[240 * 480 + 240], greaterThan(230));
      }
    }
  }, skip: !const bool.fromEnvironment('NAVO_TEST_VIDEO_ENCODER'));
}
