import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lottie/lottie.dart';
import 'package:path_provider/path_provider.dart';

import 'community_badge_reference.dart';

/// All outputs have a small static cover for legacy clients, sharing and drafts.
/// Never pass a path, EXIF data from photos or the video audio track to the server.
class BadgeMediaImport {
  static const extensions = [
    'png',
    'jpg',
    'jpeg',
    'heic',
    'heif',
    'svg',
    'gif',
    'webp',
    'apng',
    'mp4',
    'mov',
    'webm',
    'tgs',
    'json',
  ];
  static const mib = 1024 * 1024;
  static const maxMedia = 20 * mib;

  static Future<CommunityBadgeReference> read(
    XFile file, {
    String? type,
  }) async {
    final ext = (type ?? file.name.split('.').last).toLowerCase();
    final len = await file.length();
    final video = const ['mp4', 'mov', 'webm', 'm4v'].contains(ext);
    if (len < 1 ||
        len >
            (video
                ? 100 * mib
                : ['json', 'tgs', 'svg'].contains(ext)
                ? 5 * mib
                : maxMedia))
      throw const FormatException('size');
    if (video) return _video(file.path, ext);
    final bytes = await file.readAsBytes();
    // Some system pickers and in-memory files omit the original extension.
    final prefix = String.fromCharCodes(bytes.take(256)).trimLeft();
    if (ext == 'tgs' ||
        ext == 'json' ||
        prefix.startsWith('{') ||
        (bytes.length >= 2 && bytes[0] == 31 && bytes[1] == 139)) {
      if (bytes.length > 5 * mib) throw const FormatException('size');
      return _vector(bytes, true);
    }
    if (ext == 'svg' ||
        prefix.startsWith('<svg') ||
        prefix.startsWith('<?xml')) {
      if (bytes.length > 5 * mib) throw const FormatException('size');
      return _vector(bytes, false);
    }
    final animated = animationKind(bytes);
    if (animated == 'apng') return _video(file.path, 'apng');
    if (animated != null) {
      final cover = await CommunityBadgeReference.prepare(
        bytes,
        maxInputBytes: maxMedia,
      );
      return cover.withMedia(animated, bytes);
    }
    return _photo(bytes);
  }

  // Read container chunks rather than mistaking strings inside a compressed image for flags.
  static String? animationKind(Uint8List bytes) {
    if (bytes.length < 12) return null;
    final view = ByteData.sublistView(bytes);
    if (view.getUint32(0) >> 8 == 0x474946) return 'gif';
    final png = view.getUint32(0) == 0x89504e47;
    final webp =
        view.getUint32(0) == 0x52494646 && view.getUint32(8) == 0x57454250;
    if (!png && !webp) return null;
    for (int i = png ? 8 : 12; i + 8 <= bytes.length;) {
      final tag = view.getUint32(i + (png ? 4 : 0));
      final n = png ? view.getUint32(i) : view.getUint32(i + 4, Endian.little);
      if (png && tag == 0x6163544c) return 'apng';
      if (webp && tag == 0x414e494d) return 'webp';
      if (png && tag == 0x49444154) break;
      i += n + (png ? 12 : 8 + n % 2);
    }
    return null;
  }

  static Future<CommunityBadgeReference> _photo(Uint8List input) async {
    final buf = await ui.ImmutableBuffer.fromUint8List(input);
    try {
      final desc = await ui.ImageDescriptor.encoded(buf);
      try {
        final edge = math.max(desc.width, desc.height);
        if (edge <= 511 &&
            input.length <= CommunityBadgeReference.maxSourceBytes)
          return await CommunityBadgeReference.prepare(input);
        final scale = math.min(1.0, 1600 / edge);
        final codec = await desc.instantiateCodec(
          targetWidth: math.max(1, (desc.width * scale).round()),
          targetHeight: math.max(1, (desc.height * scale).round()),
        );
        try {
          final frame = await codec.getNextFrame();
          try {
            final bytes = (await frame.image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!.buffer.asUint8List();
            final cover = await CommunityBadgeReference.prepare(bytes);
            return edge > 511 ? cover.withMedia('hd', bytes) : cover;
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        desc.dispose();
      }
    } finally {
      buf.dispose();
    }
  }

  static Future<CommunityBadgeReference> _vector(
    Uint8List raw,
    bool lottie,
  ) async {
    var data = raw;
    if (lottie && raw.length > 2 && raw[0] == 31 && raw[1] == 139) {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in Stream<List<int>>.value(
        raw,
      ).transform(gzip.decoder)) {
        if (bytes.length + chunk.length > 5 * mib)
          throw const FormatException('size');
        bytes.add(chunk);
      }
      data = bytes.takeBytes();
    }
    final text = utf8.decode(data);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final edge = lottie ? 510 : 1200;
    if (lottie) {
      final json = jsonDecode(text) as Map;
      if (json['layers'] is! List ||
          (json['layers'] as List).isEmpty ||
          json['fr'] is! num ||
          json['fr'] <= 0 ||
          json['fr'] > 120 ||
          ((json['op'] - json['ip']) / json['fr']) > 30 ||
          RegExp(r'"(?:u|p)"\s*:\s*"\s*[^"]+|"x"\s*:\s*"').hasMatch(text))
        throw const FormatException('vector');
      final composition = await LottieComposition.fromBytes(data);
      final drawable = LottieDrawable(composition)..setProgress(0.2);
      drawable.draw(
        canvas,
        Rect.fromLTWH(0, 0, edge.toDouble(), edge.toDouble()),
        fit: BoxFit.contain,
      );
    } else {
      if (RegExp(
        r'<!DOCTYPE|<script|<image|<foreignObject|(?:href|src)\s*=\s*["'
        "'"
        r'](?!#)|url\(\s*(?!#)',
        caseSensitive: false,
      ).hasMatch(text))
        throw const FormatException('vector');
      final info = await vg.loadPicture(SvgStringLoader(text), null);
      try {
        final size = info.size;
        final scale = edge / math.max(size.width, size.height);
        if (!scale.isFinite || scale <= 0) throw const FormatException();
        canvas.translate(
          (edge - size.width * scale) / 2,
          (edge - size.height * scale) / 2,
        );
        canvas.scale(scale);
        canvas.drawPicture(info.picture);
      } finally {
        info.picture.dispose();
      }
    }
    final pic = recorder.endRecording();
    try {
      final frame = await pic.toImage(edge, edge);
      try {
        final bytes = (await frame.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
        final cover = await CommunityBadgeReference.prepare(bytes);
        return cover.withMedia(lottie ? 'json' : 'hd', lottie ? data : bytes);
      } finally {
        frame.dispose();
      }
    } finally {
      pic.dispose();
    }
  }

  static List<String> inputArgs(String path, String ext) => [
    '-protocol_whitelist',
    'file',
    '-format_whitelist',
    ext == 'apng' ? 'apng' : 'mov,matroska,webm',
    '-threads',
    '2',
    '-i',
    path,
  ];

  static List<String> videoArgs(
    String path,
    String ext,
    String poster,
    String target, {
    required bool keepWebm,
  }) => [
    '-nostdin',
    '-v',
    'error',
    '-y',
    '-filter_threads',
    '2',
    ...inputArgs(path, ext),
    '-map',
    '0:v:0',
    '-frames:v',
    '1',
    '-vf',
    'scale=510:510:force_original_aspect_ratio=decrease',
    '-threads',
    '1',
    poster,
    if (!keepWebm) ...[
      '-map',
      '0:v:0',
      '-an',
      '-sn',
      '-dn',
      '-map_metadata',
      '-1',
      '-map_chapters',
      '-1',
      '-vf',
      'fps=30,scale=960:960:force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1',
      '-c:v',
      'libx264',
      '-threads',
      '2',
      '-preset',
      'veryfast',
      '-crf',
      '22',
      '-maxrate',
      '2200k',
      '-bufsize',
      '4000k',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      target,
    ],
  ];

  static Future<CommunityBadgeReference> _video(String path, String ext) async {
    if (!File(path).isAbsolute) throw const FormatException();
    final probe = await FFprobeKit.getMediaInformationFromCommandArguments([
      '-v',
      'error',
      '-print_format',
      'json',
      '-show_format',
      '-show_streams',
      ...inputArgs(path, ext),
    ]);
    final info = probe.getMediaInformation();
    final streams = info?.getStreams() ?? [];
    final video = streams.where((s) => s.getType() == 'video').firstOrNull;
    if (video == null ||
        (video.getWidth() ?? 0) * (video.getHeight() ?? 0) > 36000000)
      throw const FormatException('video');
    final seconds = double.tryParse(info?.getDuration() ?? '');
    final limit = ext == 'apng' ? 30 : 60;
    if (seconds != null && (!seconds.isFinite || seconds > limit + 0.05))
      throw const FormatException('duration');
    final keep =
        ext == 'webm' &&
        streams.length == 1 &&
        video.getCodec() == 'vp9' &&
        seconds != null &&
        (video.getWidth() ?? 0) <= 1024 &&
        (video.getHeight() ?? 0) <= 1024 &&
        await File(path).length() <= maxMedia;
    final dir = await (await getTemporaryDirectory()).createTemp('badge-');
    try {
      final poster = '${dir.path}/cover.png', target = '${dir.path}/badge.mp4';
      final args = videoArgs(path, ext, poster, target, keepWebm: keep);
      if (!keep) args.insertAll(args.length - 1, ['-t', '${limit + 1}']);
      final run = await FFmpegKit.executeWithArguments(args);
      if (!ReturnCode.isSuccess(await run.getReturnCode()))
        throw const FormatException('video');
      final media = File(keep ? path : target);
      if (await media.length() > maxMedia) throw const FormatException('size');
      if (!keep) {
        final result = (await FFprobeKit.getMediaInformation(
          target,
        )).getMediaInformation();
        final duration = double.tryParse(result?.getDuration() ?? '');
        if (duration == null || duration <= 0 || duration > limit + 0.05)
          throw const FormatException('duration');
      }
      final cover = await CommunityBadgeReference.prepare(
        await File(poster).readAsBytes(),
      );
      return cover.withMedia(keep ? 'webm' : 'mp4', await media.readAsBytes());
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
