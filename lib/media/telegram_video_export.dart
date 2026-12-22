import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../chat/local_video_thumbnail.dart';
import '../chat/selected_video_preview.dart';
import '../components/navo_glass_dialog.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';

List<String> telegramVideoArguments(
  String source,
  String target, {
  required bool story,
}) {
  const portrait =
      'scale=720:1280:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=720:1280:(ow-iw)/2:(oh-ih)/2:black';
  // Mask the encoded luma and both subsampled chroma planes. A circular
  // preview alone would leave the corners visible in the recipient's file.
  const circle =
      "scale=480:480:force_original_aspect_ratio=increase,crop=480:480,format=yuv420p,"
      "geq=lum='if(lte(hypot(X-W/2,Y-H/2),W/2-1),lum(X,Y),16)':"
      "cb='if(lte(hypot(X-W/2,Y-H/2),W/2-1),cb(X,Y),128)':"
      "cr='if(lte(hypot(X-W/2,Y-H/2),W/2-1),cr(X,Y),128)'";
  return [
    '-nostdin',
    '-v',
    'error',
    '-n',
    '-protocol_whitelist',
    'file',
    '-format_whitelist',
    'mov,matroska,webm,avi,mpegts',
    '-threads',
    '2',
    '-filter_threads',
    '2',
    '-i',
    source,
    '-t',
    '60',
    '-map',
    '0:v:0',
    '-map',
    '0:a:0?',
    '-map_metadata',
    '-1',
    '-map_chapters',
    '-1',
    '-vf',
    'fps=30,${story ? portrait : circle},setsar=1',
    '-c:v',
    story ? 'libx265' : 'libx264',
    '-threads',
    '2',
    '-preset',
    'ultrafast',
    '-crf',
    story ? '26' : '23',
    '-g',
    '30',
    '-pix_fmt',
    'yuv420p',
    if (story) ...[
      '-x265-params',
      'pools=2:frame-threads=2:scenecut=0:log-level=error',
      '-tag:v',
      'hvc1',
    ],
    '-c:a',
    'aac',
    '-ac',
    '1',
    '-b:a',
    '96k',
    '-movflags',
    '+faststart',
    target,
  ];
}

class TelegramVideo {
  const TelegramVideo(this.file, this.seconds, this.silent);
  final File file;
  final double seconds;
  final bool silent;
  Future<void> discard() async {
    try {
      await file.delete();
    } on FileSystemException {
      /* already released */
    }
  }

  Map<String, dynamic> get storyInput => {
    '@type': 'inputStoryContentVideo',
    'video': {'@type': 'inputFileLocal', 'path': file.path},
    'added_sticker_file_ids': <int>[],
    'duration': seconds,
    'cover_frame_timestamp': 0.0,
    'is_animation': silent,
  };
  Map<String, dynamic> noteInput(bool once) => {
    '@type': 'inputMessageVideoNote',
    'video_note': {
      '@type': 'inputVideoNote',
      'video_note': {'@type': 'inputFileLocal', 'path': file.path},
      'length': 480,
      'duration': seconds.ceil().clamp(1, 60),
    },
    if (once)
      'self_destruct_type': {'@type': 'messageSelfDestructTypeImmediately'},
  };
}

Future<TelegramVideo?> prepareTelegramVideo(
  BuildContext context,
  String path, {
  required bool story,
}) async {
  final video = await showNavoGlassDialog<TelegramVideo>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Export(path, story),
  );
  return video;
}

class _Export extends StatefulWidget {
  const _Export(this.source, this.story);
  final String source;
  final bool story;
  @override
  State<_Export> createState() => _ExportState();
}

class _ExportState extends State<_Export> {
  int? sessionId;
  bool finished = false;
  @override
  void initState() {
    super.initState();
    unawaited(_encode());
  }

  Future<void> _encode() async {
    File? output;
    try {
      final input = File(widget.source);
      if (!input.isAbsolute || !await input.exists())
        throw const FormatException();
      final dir = await getTemporaryDirectory();
      output = File(
        '${dir.path}${Platform.pathSeparator}navo-export-${DateTime.now().microsecondsSinceEpoch}.mp4',
      );
      if (!mounted) return;
      final done = Completer<bool>();
      final job = await FFmpegKit.executeWithArgumentsAsync(
        telegramVideoArguments(input.path, output.path, story: widget.story),
        (s) async {
          if (!done.isCompleted)
            done.complete(ReturnCode.isSuccess(await s.getReturnCode()));
        },
      );
      sessionId = job.getSessionId();
      if (!mounted && sessionId != null) await FFmpegKit.cancel(sessionId);
      final success = await done.future.timeout(const Duration(minutes: 5));
      sessionId = null;
      if (!mounted) return;
      if (!success) throw const FormatException();
      final probe = await FFprobeKit.getMediaInformation(output.path);
      final info = probe.getMediaInformation()!;
      final stream = info.getStreams().firstWhere(
        (s) => s.getType() == 'video',
      );
      final seconds = double.parse(info.getDuration()!);
      if (!seconds.isFinite ||
          seconds <= 0 ||
          seconds > 60.1 ||
          stream.getWidth() != (widget.story ? 720 : 480) ||
          stream.getHeight() != (widget.story ? 1280 : 480) ||
          stream.getCodec() != (widget.story ? 'hevc' : 'h264'))
        throw const FormatException();
      final result = TelegramVideo(
        output,
        seconds.clamp(0.0, 60.0),
        !info.getStreams().any((s) => s.getType() == 'audio'),
      );
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      if (route.isCurrent) {
        Navigator.pop(context, result);
        finished = true;
      } else {
        // An app-lock or account dialog is above this editor. Never pop it.
        Navigator.of(context).removeRoute(route);
      }
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == false) {
        final route = ModalRoute.of(context)!;
        if (route.isActive) Navigator.of(context).removeRoute(route);
      } else if (mounted) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
        Navigator.pop(context);
      }
    } finally {
      if (!finished && output != null) {
        try {
          await output.delete();
        } on FileSystemException {
          /* cancelled before writing */
        }
      }
    }
  }

  @override
  void dispose() {
    if (sessionId != null) unawaited(FFmpegKit.cancel(sessionId));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NavoGlassDialog(
    title: Text(AppStrings.t(AppStringKeys.navoVideoExport)),
    content: const LinearProgressIndicator(),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(AppStrings.t(AppStringKeys.countryPickerCancel)),
      ),
    ],
  );
}

class TelegramVideoPreview extends StatelessWidget {
  const TelegramVideoPreview(this.video, {super.key, this.circle = false});
  final TelegramVideo video;
  final bool circle;
  @override
  Widget build(BuildContext context) {
    final body = Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Colors.black,
          child: LocalVideoThumbnail(
            path: video.file.path,
            fallback: const SizedBox.shrink(),
            fit: BoxFit.contain,
          ),
        ),
        Center(
          child: IconButton.filledTonal(
            tooltip:
                AppStrings.t(AppStringKeys.musicPlayerPlay) +
                ' · ${video.seconds.ceil()} s',
            onPressed: () =>
                openSelectedVideoPreview(context, () async => video.file),
            icon: const Icon(Icons.play_arrow_rounded, size: 36),
          ),
        ),
      ],
    );
    return Center(
      child: AspectRatio(
        aspectRatio: circle ? 1 : 9 / 16,
        child: circle
            ? ClipOval(child: body)
            : ClipRRect(borderRadius: BorderRadius.circular(16), child: body),
      ),
    );
  }
}
