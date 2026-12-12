import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../outgoing_media_files.dart';
import 'live_photo_files.dart';
import 'motion_photo_parser.dart';

class LivePhotoSource {
  LivePhotoSource({this.asset, this.path})
    : assert(asset != null || path != null);
  final AssetEntity? asset;
  final String? path;
  String get id => asset?.id ?? path!;
}

/// Owned by one picker session. Detection never exports the video payload.
class LivePhotoSession extends ChangeNotifier {
  LivePhotoSession({Future<Directory> Function()? temporaryDirectory})
    : _temporaryDirectory = temporaryDirectory ?? OutgoingMediaFiles.root;
  final Future<Directory> Function() _temporaryDirectory;
  final Map<String, bool> _detected = {};
  final Map<String, Future<bool>> _pending = {};
  final Map<String, MotionPhotoRange> _ranges = {};
  final Map<String, String> _originals = {};
  final Map<String, String> _videos = {};
  final Map<String, Future<File>> _exports = {};
  final _cancelTokens = <PMCancelToken>{};
  int _exportGeneration = 0;
  void cancelExports() {
    ++_exportGeneration;
    for (final token in _cancelTokens) {
      unawaited(token.cancelRequest());
    }
    _cancelTokens.clear();
  }

  final Set<String> _enabled = {};
  final Map<String, String> _versions = {};
  final Set<String> _transferred = {};
  Future<void> _laneA = Future.value(), _laneB = Future.value();
  bool _alternate = false, _disposed = false;
  Directory? _directory;
  Future<Directory>? _creatingDirectory;

  bool isLive(LivePhotoSource source) =>
      _detected[_key(source)] ??
      (Platform.isIOS && source.asset?.isLivePhoto == true);
  bool enabled(LivePhotoSource source) =>
      isLive(source) && _enabled.contains(source.id);
  void setEnabled(LivePhotoSource source, bool value) {
    if (value) {
      _enabled.add(source.id);
    } else {
      _enabled.remove(source.id);
    }
    if (!_disposed) notifyListeners();
  }

  String _key(LivePhotoSource source) => source.asset == null
      ? '${source.id}:${_versions[source.id] ?? ''}'
      : '${source.id}:${source.asset!.modifiedDateTime.millisecondsSinceEpoch}';

  Future<bool> inspect(LivePhotoSource source) async {
    if (source.path != null) {
      try {
        final stat = await File(source.path!).stat();
        _versions[source.id] =
            '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
      } catch (_) {
        return false;
      }
    }
    final key = _key(source);
    if (_detected.containsKey(key)) return _detected[key]!;
    if (_pending.containsKey(key)) return _pending[key]!;
    _alternate = !_alternate;
    final previous = _alternate ? _laneA : _laneB;
    final future = previous.then((_) async {
      if (_disposed) return false;
      var live = Platform.isIOS && source.asset?.isLivePhoto == true;
      try {
        if (!live && (Platform.isAndroid || source.asset == null)) {
          if (source.asset == null || source.asset!.type == AssetType.image) {
            final file = source.path != null
                ? File(source.path!)
                : await source.asset!.originFile;
            if (file != null) {
              final stat = await file.stat();
              final range = await compute(
                detectMotionPhoto,
                file.path,
                debugLabel: 'motion-photo-detect',
              );
              if (range != null && stat.size > 0) {
                _ranges[key] = range;
                _originals[key] = file.path;
                live = true;
              }
            }
          }
        }
      } catch (_) {
        /* Inaccessible and unsupported assets stay still. */
      }
      _detected[key] = live;
      if (!_disposed) notifyListeners();
      return live;
    });
    _pending[key] = future;
    final tail = future.then<void>((_) {});
    if (_alternate) {
      _laneA = tail;
    } else {
      _laneB = tail;
    }
    return future;
  }

  Future<File> video(LivePhotoSource source) async {
    if (_disposed || !await inspect(source)) {
      throw StateError('No motion resource');
    }
    final key = _key(source);
    final generation = _exportGeneration;
    return _exports.putIfAbsent(key, () async {
      try {
        if (!await inspect(source)) throw StateError('No motion resource');
        final existing = _videos[key];
        if (existing != null && await File(existing).exists()) {
          return File(existing);
        }
        _creatingDirectory ??= _temporaryDirectory().then(
          (dir) => dir.createTemp('navo_live_'),
        );
        _directory ??= await _creatingDirectory!;
        if (_disposed || generation != _exportGeneration) {
          throw StateError('Live Photo export cancelled');
        }
        String input;
        final range = _ranges[key];
        if (range != null) {
          input = _originals[key]!;
        } else {
          final asset = source.asset!;
          File? exported;
          final cancel = PMCancelToken();
          try {
            _cancelTokens.add(cancel);
            exported = await asset.loadFile(
              cancelToken: cancel,
              withSubtype: true,
              darwinFileType: PMDarwinAVFileType.mp4,
            );
          } catch (_) {
            /* Try the original paired video. */
          } finally {
            _cancelTokens.remove(cancel);
          }
          if (_disposed || generation != _exportGeneration) {
            throw StateError('Live Photo export cancelled');
          }
          exported ??= await asset.originFileWithSubtype;
          if (exported == null) throw StateError('Live Photo download failed');
          input = exported.path;
        }
        final ext =
            range?.extension ??
            (input.toLowerCase().endsWith('.mov') ? 'mov' : 'mp4');
        final target =
            '${_directory!.path}/${_videos.length}_${DateTime.now().microsecondsSinceEpoch}.$ext';
        if (range != null) {
          final current = await compute(detectMotionPhoto, input);
          if (current == null ||
              current.offset != range.offset ||
              current.length != range.length) {
            throw StateError('Motion photo changed during export');
          }
          await extractMotionPhoto(input, range, target);
        } else {
          await File(input).copy(target);
        }
        if (_disposed || generation != _exportGeneration) {
          await File(target).delete();
          throw StateError('Picker closed');
        }
        LivePhotoFiles.register(target);
        _videos[key] = target;
        return File(target);
      } catch (_) {
        if (_directory == null) _creatingDirectory = null;
        _exports.removeWhere((candidate, _) => candidate == key);
        rethrow;
      }
    });
  }

  /// Transfer exported files to composer ownership before closing this picker.
  void transfer(Iterable<String> paths) => _transferred.addAll(paths);

  @override
  void dispose() {
    _disposed = true;
    cancelExports();
    unawaited(_finishCleanup());
    super.dispose();
  }

  Future<void> _finishCleanup() async {
    await Future.wait([_laneA, _laneB]);
    await Future.wait(
      _exports.values.toList().map(
        (future) =>
            future.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      ),
    );
    final directory = _directory;
    if (directory != null && await directory.exists()) await _clean(directory);
  }

  Future<void> _clean(Directory directory) async {
    try {
      await for (final entity in directory.list()) {
        if (!_transferred.contains(entity.path)) {
          if (LivePhotoFiles.owns(entity.path)) {
            await LivePhotoFiles.release(entity.path);
          } else {
            await entity.delete();
          }
        }
      }
      if (await directory.list().isEmpty) await directory.delete();
    } catch (_) {
      /* OS cache cleanup can race disposal. */
    }
  }
}
