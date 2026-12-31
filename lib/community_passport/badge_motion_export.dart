import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../media/telegram_video_export.dart';
import 'badge_motion.dart';
import 'badge_motion_player.dart';
import 'badge_media_view.dart';
import 'community_badge_models.dart';

bool badgeHasMovie(String art) =>
    badgeEffect(art) != null || badgeMediaUri(art) != null;

Future<ui.Image> _coverImage(String art) async {
  final stream = NetworkImage(art).resolve(ImageConfiguration.empty);
  final result = Completer<ui.Image>();
  final listener = ImageStreamListener(
    (frame, _) {
      if (!result.isCompleted) result.complete(frame.image.clone());
      frame.dispose();
    },
    onError: (Object e, StackTrace? trace) {
      if (!result.isCompleted) result.completeError(e);
    },
  );
  stream.addListener(listener);
  try {
    return await result.future.timeout(const Duration(seconds: 15));
  } finally {
    stream.removeListener(listener);
  }
}

// Only encode on an explicit user action. No outgoing file contains an audio
// stream, an account identifier, an upload token, or the input file metadata.
Future<TelegramVideo> renderBadgeMovie(
  CommunityBadgeCampaign badge, {
  CommunityBadgeClaim? claim,
  required bool portrait,
  required bool Function() current,
}) async {
  final url = badge.artworkUrl;
  final link = claim?.proofUrl ?? badge.claimUrl;
  final tmp = await getTemporaryDirectory();
  final dir = await tmp.createTemp('navo-motion-');
  final output = File('${dir.path}.mp4');
  const width = 720;
  final height = portrait ? 1280 : 720;
  final size = portrait ? 576.0 : 704.0;
  final top = portrait ? 110.0 : 8.0;
  final target = Rect.fromLTWH((width - size) / 2, top, size, size);
  final media = badgeMediaUri(url);
  final vector =
      badgeEffect(url) != null || media?.path.endsWith('.json') == true;
  final qr = QrPainter(data: link, version: QrVersions.auto, gapless: true);
  LottieComposition? scene;
  try {
    if (badgeEffect(url) != null) {
      final src = await _coverImage(badgeCover(url));
      try {
        scene = await badgeComposition(url, src);
      } finally {
        src.dispose();
      }
    } else {
      if (media == null || media.host != 'jvqrqmbinwzdbxvyrvlz.supabase.co')
        throw StateError('invalid_media');
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12);
      try {
        final request = await client.getUrl(media);
        request.followRedirects = false;
        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
        if (response.statusCode != 200) throw StateError('media_unavailable');
        var count = 0;
        final file = File('${dir.path}/source');
        await response
            .timeout(const Duration(seconds: 10))
            .map((chunk) {
              count += chunk.length;
              if (count > 20 * 1024 * 1024) throw StateError('size');
              return chunk;
            })
            .pipe(file.openWrite());
        if (vector)
          scene = await LottieComposition.fromBytes(await file.readAsBytes());
      } finally {
        client.close(force: true);
      }
    }
    final drawable = scene == null ? null : LottieDrawable(scene);
    final duration = scene == null
        ? 3.0
        : (scene.duration.inMilliseconds / 1000).clamp(.5, 6.0);
    final length = vector ? (duration * 30).round() : 1;
    final bounds = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    for (int i = 0; i < length; i++) {
      if (!current()) throw StateError('account_changed');
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        bounds,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xff14284b), Color(0xff2755b4)],
          ).createShader(bounds),
      );
      if (portrait) {
        void line(String value, double y, double font) {
          final p = TextPainter(
            text: TextSpan(
              text: value,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: font,
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: 644);
          p.paint(canvas, Offset((width - p.width) / 2, y));
          p.dispose();
        }

        line('Navo Badges', 62, 30);
        line(badge.badgeTitle, 694, 45);
        line(
          claim == null
              ? 'Navo'
              : '#${claim.serialNumber.toString().padLeft(4, '0')}',
          778,
          32,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(196, 863, 328, 328),
            const Radius.circular(23),
          ),
          Paint()..color = Colors.white,
        );
        canvas.save();
        canvas.translate(224, 891);
        qr.paint(canvas, const Size.square(272));
        canvas.restore();
      }
      drawable?.setProgress(i / length);
      drawable?.draw(canvas, target);
      final picture = recorder.endRecording();
      final frame = await picture.toImage(width, height);
      picture.dispose();
      try {
        final pixels = await frame.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${dir.path}/$i.png',
        ).writeAsBytes(pixels!.buffer.asUint8List());
      } finally {
        frame.dispose();
      }
    }
    final args = [
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      if (!vector) ...['-loop', '1'],
      '-framerate',
      '30',
      '-i',
      '${dir.path}/%d.png',
      if (!vector) ...[
        '-protocol_whitelist',
        'file',
        '-stream_loop',
        '-1',
        '-i',
        '${dir.path}/source',
        '-filter_complex',
        '[1:v]scale=${size.toInt()}:${size.toInt()}:force_original_aspect_ratio=decrease[fg];[0:v][fg]overlay=(W-w)/2:${top.toInt()}+(${size.toInt()}-h)/2',
      ],
      '-t',
      '$duration',
      '-an',
      '-map_metadata',
      '-1',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-threads',
      '2',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      output.path,
    ];
    if (!current()) throw StateError('account_changed');
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      if ((await Process.run('ffmpeg', args)).exitCode != 0)
        throw StateError('encode_failed');
    } else {
      final session = await FFmpegKit.executeWithArguments(args);
      if (!ReturnCode.isSuccess(await session.getReturnCode()))
        throw StateError('encode_failed');
    }
    if (!current() || await output.length() == 0)
      throw StateError('encode_failed');
    return TelegramVideo(output, duration, true);
  } catch (_) {
    if (await output.exists()) await output.delete();
    rethrow;
  } finally {
    scene?.images['mark']?.loadedImage?.dispose();
    await dir.delete(recursive: true);
  }
}

Future<void> shareBadgeMovie(
  BuildContext context,
  CommunityBadgeCampaign badge,
  CommunityBadgeClaim? claim,
  bool portrait,
  bool Function() current,
) async {
  final movie = await renderBadgeMovie(
    badge,
    claim: claim,
    portrait: portrait,
    current: current,
  );
  try {
    if (!context.mounted || !current()) return;
    final box = context.findRenderObject() as RenderBox;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(movie.file.path, mimeType: 'video/mp4')],
        text: claim?.proofUrl ?? badge.claimUrl,
        sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  } finally {
    await movie.discard();
  }
}
