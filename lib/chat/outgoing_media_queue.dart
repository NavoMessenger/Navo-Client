import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../tdlib/td_client.dart';
import 'composer_local_media.dart';
import 'media_send_prepare.dart';
import 'media_work_pool.dart';
import 'outgoing_media_files.dart';
import 'outgoing_send_context.dart';

typedef MediaPreparation =
    Future<String> Function(
      String path,
      ComposerLocalMediaKind kind,
      MediaSendQuality quality,
      bool sendAsFile,
      OutgoingMediaGeometryCache cache,
    );
typedef MediaContentBuilder =
    Future<Map<String, dynamic>> Function(
      String path,
      ComposerLocalMediaKind kind,
      Map<String, dynamic>? caption,
      OutgoingMediaGeometryCache cache,
    );

/// Owns confirmed local work independently of a chat route. Uploads themselves
/// remain TDLib-owned; completing this queue means submission, not delivery.
enum LocalMediaSendState { queued, preparing, failed, cancelled, submitted }

class MediaSendCancelled implements Exception {
  const MediaSendCancelled();
}

class MediaSendPermissionException implements Exception {
  const MediaSendPermissionException();
}

Map<String, dynamic> _paidItem(Map<String, dynamic> content) {
  final video = content['@type'] == 'inputMessageVideo';
  if (!video && content['@type'] != 'inputMessagePhoto') {
    throw const MediaSendPermissionException();
  }
  final key = video ? 'video' : 'photo';
  final input = content[key] as Map<String, dynamic>;
  return {
    '@type': 'inputPaidMedia',
    'type': video
        ? {
            '@type': 'inputPaidMediaTypeVideo',
            for (final field in [
              'duration',
              'supports_streaming',
              'cover',
              'start_timestamp',
            ])
              if (input.containsKey(field)) field: input[field],
          }
        : {'@type': 'inputPaidMediaTypePhoto', 'video': ?input['video']},
    'media': input[key],
    for (final field in [
      'width',
      'height',
      'thumbnail',
      'added_sticker_file_ids',
    ])
      if (input.containsKey(field)) field: input[field],
  };
}

class OutgoingMediaQueue extends ChangeNotifier {
  OutgoingMediaQueue({
    required this.isClientAvailable,
    required this.submit,
    MediaPreparation? prepare,
    MediaContentBuilder? buildContent,
  }) : prepare = prepare ?? _prepare,
       buildContent = buildContent ?? _build;

  static final shared = OutgoingMediaQueue(
    isClientAvailable: TdClient.shared.isClientReady,
    submit: TdClient.shared.sendTo,
  );

  final bool Function(int) isClientAvailable;
  final void Function(Map<String, dynamic>, int) submit;
  final MediaPreparation prepare;
  final MediaContentBuilder buildContent;
  final _tails = <(int, int, int?, OutgoingMessageTopicKind), Future<void>>{};
  final _jobs = <OutgoingMediaJob>[];
  List<OutgoingMediaJob> jobsFor(int client, int chat, int? thread) =>
      List.unmodifiable(
        _jobs.where(
          (job) =>
              job.context.clientId == client &&
              job.context.chatId == chat &&
              job.context.messageThreadId == thread &&
              job.state != LocalMediaSendState.submitted &&
              job.state != LocalMediaSendState.cancelled,
        ),
      );
  bool _notificationPending = false;
  void _changed() {
    if (_notificationPending) return;
    _notificationPending = true;
    scheduleMicrotask(() {
      _notificationPending = false;
      notifyListeners();
    });
  }

  Future<void> enqueue(OutgoingMediaJob job) {
    if (!_jobs.contains(job)) _jobs.add(job);
    final key = (
      job.context.clientId,
      job.context.chatId,
      job.context.messageThreadId,
      job.context.topicKind,
    );
    final queued = Stopwatch()..start();
    job.state = LocalMediaSendState.queued;
    _changed();
    final result = (_tails[key] ?? Future<void>.value()).then((_) async {
      OutgoingMediaDiagnostics.lastQueueWaitMicros = queued.elapsedMicroseconds;
      final work = Stopwatch()..start();
      try {
        _check(job);
        job.state = LocalMediaSendState.preparing;
        job.error = null;
        job.preparedItems = job.submittedItems;
        _changed();
        await _run(job);
        job.state = LocalMediaSendState.submitted;
        _jobs.remove(job);
      } on MediaSendCancelled {
        job.state = LocalMediaSendState.cancelled;
        await _releaseUnsubmitted(job);
        _jobs.remove(job);
      } catch (error) {
        job.error = error;
        job.state = LocalMediaSendState.failed;
        rethrow;
      } finally {
        OutgoingMediaDiagnostics.lastLocalSendMicros = work.elapsedMicroseconds;
        _changed();
      }
    });
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _tails[key] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_tails[key], tail)) _tails.remove(key);
      }),
    );
    return result;
  }

  Future<void> retry(OutgoingMediaJob job, {bool original = false}) async {
    if (job.state != LocalMediaSendState.failed) return;
    if (original) job.quality = MediaSendQuality.original;
    await _releasePrepared(job);
    job._geometry.clear();
    job.cancelled = false;
    return enqueue(job);
  }

  void cancel(OutgoingMediaJob job) {
    if (job.state == LocalMediaSendState.submitted) return;
    job.cancelled = true;
    if (job.state == LocalMediaSendState.failed ||
        job.state == LocalMediaSendState.queued) {
      job.state = LocalMediaSendState.cancelled;
      _jobs.remove(job);
      unawaited(_releaseUnsubmitted(job));
    }
    _changed();
  }

  Future<void> _releasePrepared(OutgoingMediaJob job) async {
    for (final path in job._prepared.values.toSet()) {
      if (!job._submittedPaths.contains(path) &&
          !job.items.any((item) => item.path == path)) {
        await OutgoingMediaFiles.release(path);
      }
    }
    job._prepared.clear();
  }

  Future<void> _releaseUnsubmitted(OutgoingMediaJob job) async {
    await _releasePrepared(job);
    for (final item in job.items) {
      if (!job._submittedSources.contains(item.path) &&
          !job._submittedPaths.contains(item.path)) {
        await OutgoingMediaFiles.release(item.path);
      }
    }
  }

  void _check(OutgoingMediaJob job) {
    if (job.cancelled) throw const MediaSendCancelled();
    if (!isClientAvailable(job.context.clientId)) {
      throw StateError('TDLib account is unavailable');
    }
    job.validate?.call();
  }

  Future<void> _run(OutgoingMediaJob job) async {
    final paid = job.unlockStars != 0;
    // Never split a priced selection or fall back to a free upload.
    if (paid &&
        (job.unlockStars < 1 ||
            job.context.paidMessageStarCount != 0 ||
            !supportsPaidMedia(job.items, asFile: job.sendAsFile))) {
      throw const MediaSendPermissionException();
    }
    final cache = job._geometry;
    final visuals = <MediaSendItem>[],
        docs = <MediaSendItem>[],
        gifs = <MediaSendItem>[];
    for (final item in job.items) {
      if (job.sendAsFile || item.kind == ComposerLocalMediaKind.document) {
        docs.add(item);
      } else if (item.kind == ComposerLocalMediaKind.animation) {
        gifs.add(item);
      } else {
        visuals.add(item);
      }
    }
    var batchNumber = 0;
    for (final family in [visuals, docs, gifs]) {
      final chunkSize = identical(family, gifs) ? 1 : 10;
      for (var offset = 0; offset < family.length; offset += chunkSize) {
        if (batchNumber++ < job.submittedRequests) continue;
        _check(job);
        final contents = <Map<String, dynamic>>[];
        final chunk = family.sublist(
          offset,
          math.min(offset + chunkSize, family.length),
        );
        final paths = <String>[];
        for (var start = 0; start < chunk.length; start += 2) {
          final end = math.min(start + 2, chunk.length);
          final pair = await Future.wait([
            for (var index = start; index < end; index++)
              () async {
                _check(job);
                final item = chunk[index];
                final path =
                    job._prepared[item.path] ??
                    await (job.sendAsFile ||
                            item.kind == ComposerLocalMediaKind.document ||
                            item.kind == ComposerLocalMediaKind.animation
                        ? prepare(
                            item.path,
                            item.kind,
                            job.quality,
                            job.sendAsFile,
                            cache,
                          )
                        : MediaWorkPool.shared.run<String>(() async {
                            _check(job);
                            return prepare(
                              item.path,
                              item.kind,
                              job.quality,
                              job.sendAsFile,
                              cache,
                            );
                          }));
                job._prepared[item.path] = path;
                _check(job);
                final kind = job.sendAsFile
                    ? ComposerLocalMediaKind.document
                    : item.kind;
                final caption = job.submittedRequests == 0 && index == 0
                    ? job.caption
                    : null;
                final content = await buildContent(path, kind, caption, cache);
                job.preparedItems++;
                _changed();
                return (path, content);
              }(),
          ]);
          paths.addAll(pair.map((entry) => entry.$1));
          contents.addAll(pair.map((entry) => entry.$2));
        }
        _check(job);
        final single = paid
            ? {
                '@type': 'inputMessagePaidMedia',
                'star_count': job.unlockStars,
                'paid_media': contents.map(_paidItem).toList(),
                'caption': ?job.caption,
              }
            : contents.length == 1
            ? contents.single
            : null;
        await OutgoingMediaFiles.handOff(paths);
        _check(job);
        final request = job.context
            .copyWith(sendingId: job.nextSendingId())
            .attach({
              '@type': single != null ? 'sendMessage' : 'sendMessageAlbum',
              if (single != null)
                'input_message_content': single
              else
                'input_message_contents': contents,
            });
        submit(request, job.context.clientId);
        job.submittedRequests++;
        job.submittedItems += chunk.length;
        job._submittedPaths.addAll(paths);
        job._submittedSources.addAll(chunk.map((item) => item.path));
        job.onSubmitted?.call();
        for (final item in chunk) {
          if (!paths.contains(item.path)) {
            await OutgoingMediaFiles.release(item.path);
          }
        }
        _changed();
      }
    }
  }

  static Future<String> _prepare(
    String path,
    ComposerLocalMediaKind kind,
    MediaSendQuality quality,
    bool asFile,
    OutgoingMediaGeometryCache cache,
  ) => prepareLocalMediaPath(
    path,
    kind: kind,
    quality: quality,
    sendAsFile: asFile,
    geometryCache: cache,
  );

  static Future<Map<String, dynamic>> _build(
    String path,
    ComposerLocalMediaKind kind,
    Map<String, dynamic>? caption,
    OutgoingMediaGeometryCache cache,
  ) async => switch (kind) {
    ComposerLocalMediaKind.photo => await buildOutgoingPhotoContent(
      path,
      caption: caption,
      geometryCache: cache,
    ),
    ComposerLocalMediaKind.video => await buildOutgoingVideoContent(
      path,
      caption: caption,
      geometryCache: cache,
    ),
    ComposerLocalMediaKind.document => {
      '@type': 'inputMessageDocument',
      'document': {
        '@type': 'inputDocument',
        'document': {'@type': 'inputFileLocal', 'path': path},
      },
      'caption': ?caption,
    },
    ComposerLocalMediaKind.animation => {
      '@type': 'inputMessageAnimation',
      'animation': {
        '@type': 'inputAnimation',
        'animation': {'@type': 'inputFileLocal', 'path': path},
      },
      'caption': ?caption,
    },
  };
}

class OutgoingMediaJob {
  OutgoingMediaJob({
    required this.context,
    required Iterable<MediaSendItem> items,
    required this.nextSendingId,
    this.caption,
    this.onSubmitted,
    this.validate,
    this.sendAsFile = false,
    this.unlockStars = 0,
    this.quality = MediaSendQuality.compressed,
  }) : items = List.unmodifiable(
         items.map(
           (item) => MediaSendItem(
             path: item.effectivePath,
             kind: item.kind,
             mimeType: item.mimeType,
           ),
         ),
       );

  final OutgoingSendContext context;
  final List<MediaSendItem> items;
  final Map<String, dynamic>? caption;
  final bool sendAsFile;
  final int unlockStars;
  MediaSendQuality quality;
  final int Function() nextSendingId;
  final VoidCallback? onSubmitted;
  final VoidCallback? validate;
  LocalMediaSendState state = LocalMediaSendState.queued;
  Object? error;
  bool cancelled = false;
  int preparedItems = 0, submittedItems = 0;
  final _prepared = <String, String>{};
  final _submittedPaths = <String>{}, _submittedSources = <String>{};
  final _geometry = OutgoingMediaGeometryCache();
  int submittedRequests = 0;
}
