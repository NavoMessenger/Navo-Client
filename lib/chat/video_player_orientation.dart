//
//  video_player_orientation.dart
//
//  Phone fullscreen video: decoded dimensions select orientation; an explicit
//  user override wins. Restore the host orientation when its owner releases.
//

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Logical shortest-side threshold matching [_usesPhoneFullscreen].
const double kVideoPlayerPhoneShortestSide = 600;

/// Preferred orientations when the app is not in a phone fullscreen player.
const List<DeviceOrientation> kAppPortraitPreferredOrientations = [
  DeviceOrientation.portraitUp,
];

/// Free orientations for tablet / desktop (and legacy unlock callers).
const List<DeviceOrientation> kVideoPlayerUnlockedOrientations = [
  DeviceOrientation.portraitUp,
  DeviceOrientation.portraitDown,
  DeviceOrientation.landscapeLeft,
  DeviceOrientation.landscapeRight,
];

/// 移动端全屏播放器内“手动横屏”按钮使用的朝向（仅当前会话生效）。
const List<DeviceOrientation> kVideoPlayerManualLandscapeOrientations = [
  DeviceOrientation.landscapeLeft,
  DeviceOrientation.landscapeRight,
];

/// Whether this process should treat the device as a phone for orientation
/// locking (not tablet / desktop).
bool videoPlayerIsPhoneFormFactor() {
  if (kIsWeb) return false;
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) return false;
  final views = ui.PlatformDispatcher.instance.views;
  if (views.isEmpty) return true;
  final view = views.first;
  final shortest = view.physicalSize.shortestSide / view.devicePixelRatio;
  return shortest < kVideoPlayerPhoneShortestSide;
}

/// Decides the default phone fullscreen orientation from decoded video pixels.
/// Square, unknown-size, looping (animation) and non-phone surfaces remain
/// portrait/default; users can still override this during the session.
bool videoPlayerShouldAutoLandscape({
  required ui.Size videoSize,
  required bool isPhoneFullscreen,
  required bool looping,
}) {
  if (!isPhoneFullscreen || looping) return false;
  if (videoSize.width <= 0 || videoSize.height <= 0) return false;
  return videoSize.width > videoSize.height;
}

/// Serializes native acknowledgements, discarding superseded queued requests.
/// Failed requests never populate the applied-state cache.
class VideoOrientationRequestQueue {
  VideoOrientationRequestQueue(this.apply);
  final Future<void> Function(List<DeviceOrientation>) apply;
  Future<void> _tail = Future<void>.value();
  List<DeviceOrientation>? _applied;
  int _version = 0;

  Future<void> request(List<DeviceOrientation> orientations) {
    final target = List<DeviceOrientation>.unmodifiable(orientations);
    final version = ++_version;
    final next = _tail.then((_) async {
      if (version != _version || listEquals(_applied, target)) return;
      _applied = null;
      await apply(target);
      if (version == _version) _applied = target;
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }
}

/// Ownership follows fullscreen instances, not asynchronous decoder callbacks.
abstract final class VideoPlayerOrientation {
  static final Map<Object, bool> _owners = {};
  static final _requests = VideoOrientationRequestQueue(_nativeApply);
  static const _channel = MethodChannel('navo/video_orientation');
  static Future<void> _uiQueue = Future<void>.value();
  static bool get landscapeOverride =>
      _owners.isNotEmpty && _owners.values.last;

  static Future<void> applyAppDefault() async {
    if (kIsWeb || _owners.isNotEmpty) return;
    await _apply(
      videoPlayerIsPhoneFormFactor()
          ? kAppPortraitPreferredOrientations
          : kVideoPlayerUnlockedOrientations,
    );
  }

  static Future<void> acquire({required Object owner}) async {
    if (!_applies || _owners.containsKey(owner)) return;
    _owners[owner] = false;
    await _syncUI();
  }

  static Future<void> release({
    required Object owner,
    bool keepLandscape = false,
    bool freeForSplit = false,
  }) async {
    if (!_owners.containsKey(owner)) return;
    final wasActive = identical(_owners.keys.last, owner);
    _owners.remove(owner);
    if (wasActive) {
      if (_owners.isNotEmpty) {
        await _apply(
          _owners.values.last
              ? kVideoPlayerManualLandscapeOrientations
              : kAppPortraitPreferredOrientations,
        );
      } else if (!keepLandscape) {
        await _apply(
          freeForSplit
              ? kVideoPlayerUnlockedOrientations
              : kAppPortraitPreferredOrientations,
        );
      }
    }
    await _syncUI();
  }

  static Future<void> setLandscapeOverride(
    bool landscape, {
    required Object owner,
  }) async {
    if (!_owners.containsKey(owner)) return;
    _owners[owner] = landscape;
    if (!identical(_owners.keys.last, owner)) return;
    await _apply(
      landscape
          ? kVideoPlayerManualLandscapeOrientations
          : kAppPortraitPreferredOrientations,
    );
  }

  static Future<void> allowFreeForSplit() async {
    if (!_applies || _owners.isNotEmpty) return;
    await _apply(kVideoPlayerUnlockedOrientations);
  }

  static Future<void> restoreAppDefault() => applyAppDefault();

  static Future<void> _syncUI() {
    final next = _uiQueue.then(
      (_) => SystemChrome.setEnabledSystemUIMode(
        _owners.isEmpty
            ? SystemUiMode.edgeToEdge
            : SystemUiMode.immersiveSticky,
      ),
    );
    _uiQueue = next.catchError((Object error) {
      debugPrint(
        '[video-orientation] system UI update failed: ${error.runtimeType}',
      );
    });
    return _uiQueue;
  }

  static Future<void> _apply(List<DeviceOrientation> orientations) async {
    try {
      await _requests.request(orientations);
    } catch (error) {
      debugPrint(
        '[video-orientation] rotation not confirmed: ${error is PlatformException ? error.code : error.runtimeType}',
      );
    }
  }

  static Future<void> _nativeApply(List<DeviceOrientation> orientations) async {
    if (Platform.isIOS) {
      final confirmed = await _channel
          .invokeMethod<bool>(
            'apply',
            orientations.map((value) => value.name).toList(),
          )
          .timeout(const Duration(seconds: 3));
      if (confirmed != true) {
        throw PlatformException(code: 'orientation_unconfirmed');
      }
    } else {
      await SystemChrome.setPreferredOrientations(orientations);
    }
  }

  static bool get _applies =>
      !kIsWeb &&
      (Platform.isIOS || Platform.isAndroid) &&
      videoPlayerIsPhoneFormFactor();
}
