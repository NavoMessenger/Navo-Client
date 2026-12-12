//
//  auto_download_media_controller.dart
//
//  Persists Navo's auto-download media preferences and mirrors them into
//  TDLib's per-network autoDownloadSettings.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_client.dart';

@visibleForTesting
Map<String, dynamic> mergeAutoDownloadSettings({
  required Map<String, dynamic> current,
  required bool highResolutionPhotos,
  required String networkType,
  bool videosEnabled = true,
  bool filesEnabled = true,
  bool? preloadNextAudio,
}) {
  final mobile = networkType == 'networkTypeMobile';
  final wifi = networkType == 'networkTypeWiFi';
  final merged = <String, dynamic>{
    ...current,
    '@type': 'autoDownloadSettings',
    'max_photo_file_size': highResolutionPhotos
        ? 20 * 1024 * 1024
        : 1 * 1024 * 1024,
    'max_video_file_size': videosEnabled
        ? mobile
              ? 16 * 1024 * 1024
              : wifi
              ? 64 * 1024 * 1024
              : 100 * 1024 * 1024
        : 0,
    'max_other_file_size': filesEnabled
        ? mobile
              ? 8 * 1024 * 1024
              : wifi
              ? 32 * 1024 * 1024
              : 100 * 1024 * 1024
        : 0,
    'preload_large_videos': false,
    'preload_next_audio': preloadNextAudio ?? !mobile,
  };
  merged.remove('@extra');
  return merged;
}

class AutoDownloadMediaController extends ChangeNotifier {
  AutoDownloadMediaController._();
  static final AutoDownloadMediaController shared =
      AutoDownloadMediaController._();

  static const _mobileKey = 'autoDownload.highResImages.mobile';
  static const _wifiKey = 'autoDownload.highResImages.wifi';
  static const _mobileVideosKey = 'autoDownload.videos.mobile';
  static const _wifiVideosKey = 'autoDownload.videos.wifi';
  static const _mobileFilesKey = 'autoDownload.files.mobile';
  static const _wifiFilesKey = 'autoDownload.files.wifi';
  static const _mobileAudioKey = 'autoDownload.nextAudio.mobile';
  static const _wifiAudioKey = 'autoDownload.nextAudio.wifi';
  static const _otherImagesKey = 'autoDownload.highResImages.other';
  static const _otherVideosKey = 'autoDownload.videos.other';
  static const _otherFilesKey = 'autoDownload.files.other';
  static const _otherAudioKey = 'autoDownload.nextAudio.other';
  static const _highResPhotoLimit = 20 * 1024 * 1024;

  final TdClient _client = TdClient.shared;
  SharedPreferences? _prefs;
  StreamSubscription<int>? _readySub;
  StreamSubscription<int>? _activeSub;
  final Map<int, bool> _mobileHighResImagesBySlot = {};
  final Map<int, bool> _wifiHighResImagesBySlot = {};
  final Map<int, bool> _mobileVideosBySlot = {};
  final Map<int, bool> _wifiVideosBySlot = {};
  final Map<int, bool> _mobileFilesBySlot = {};
  final Map<int, bool> _wifiFilesBySlot = {};
  final Map<int, bool> _mobileAudioBySlot = {};
  final Map<int, bool> _wifiAudioBySlot = {};
  final Map<int, bool> _otherHighResImagesBySlot = {};
  final Map<int, bool> _otherVideosBySlot = {};
  final Map<int, bool> _otherFilesBySlot = {};
  final Map<int, bool> _otherAudioBySlot = {};
  final Map<int, Future<void>> _applyTails = {};
  final Set<int> _applyingSlots = {};

  bool get mobileHighResImages =>
      _mobileHighResImagesBySlot[_client.activeSlot] ?? false;
  bool get wifiHighResImages =>
      _wifiHighResImagesBySlot[_client.activeSlot] ?? true;
  bool get mobileVideos => _mobileVideosBySlot[_client.activeSlot] ?? true;
  bool get wifiVideos => _wifiVideosBySlot[_client.activeSlot] ?? true;
  bool get mobileFiles => _mobileFilesBySlot[_client.activeSlot] ?? true;
  bool get wifiFiles => _wifiFilesBySlot[_client.activeSlot] ?? true;
  bool get mobileNextAudio => _mobileAudioBySlot[_client.activeSlot] ?? false;
  bool get wifiNextAudio => _wifiAudioBySlot[_client.activeSlot] ?? true;
  bool get otherHighResImages =>
      _otherHighResImagesBySlot[_client.activeSlot] ?? true;
  bool get otherVideos => _otherVideosBySlot[_client.activeSlot] ?? true;
  bool get otherFiles => _otherFilesBySlot[_client.activeSlot] ?? true;
  bool get otherNextAudio => _otherAudioBySlot[_client.activeSlot] ?? true;
  bool get isApplying => _applyingSlots.contains(_client.activeSlot);

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _loadSlot(_client.activeSlot);
    _readySub ??= _client.onAuthorizationReady.listen((slot) {
      _loadSlot(slot);
      unawaited(apply(accountSlot: slot).catchError((_) {}));
    });
    _activeSub ??= _client.onActiveClientChanged.listen((slot) {
      _loadSlot(slot);
      notifyListeners();
    });
  }

  String _slotKey(String base, int slot) => '$base.slot.$slot';

  void _loadSlot(int slot) {
    final prefs = _prefs;
    if (prefs == null) return;
    _mobileHighResImagesBySlot.putIfAbsent(
      slot,
      () =>
          prefs.getBool(_slotKey(_mobileKey, slot)) ??
          prefs.getBool(_mobileKey) ??
          false,
    );
    _wifiHighResImagesBySlot.putIfAbsent(
      slot,
      () =>
          prefs.getBool(_slotKey(_wifiKey, slot)) ??
          prefs.getBool(_wifiKey) ??
          true,
    );
    _loadBool(_mobileVideosBySlot, _mobileVideosKey, slot, true);
    _loadBool(_wifiVideosBySlot, _wifiVideosKey, slot, true);
    _loadBool(_mobileFilesBySlot, _mobileFilesKey, slot, true);
    _loadBool(_wifiFilesBySlot, _wifiFilesKey, slot, true);
    _loadBool(_mobileAudioBySlot, _mobileAudioKey, slot, false);
    _loadBool(_wifiAudioBySlot, _wifiAudioKey, slot, true);
    _loadBool(_otherHighResImagesBySlot, _otherImagesKey, slot, true);
    _loadBool(_otherVideosBySlot, _otherVideosKey, slot, true);
    _loadBool(_otherFilesBySlot, _otherFilesKey, slot, true);
    _loadBool(_otherAudioBySlot, _otherAudioKey, slot, true);
  }

  void _loadBool(Map<int, bool> target, String key, int slot, bool fallback) {
    target.putIfAbsent(
      slot,
      () => _prefs?.getBool(_slotKey(key, slot)) ?? fallback,
    );
  }

  Future<void> _setTypePreference(
    Map<int, bool> target,
    String key,
    bool value,
  ) async {
    final slot = _client.activeSlot;
    _loadSlot(slot);
    final previous = target[slot] ?? false;
    if (previous == value) return;
    target[slot] = value;
    notifyListeners();
    try {
      await _prefs?.setBool(_slotKey(key, slot), value);
      await apply(accountSlot: slot);
    } catch (_) {
      target[slot] = previous;
      await _prefs?.setBool(_slotKey(key, slot), previous);
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setMobileVideos(bool value) =>
      _setTypePreference(_mobileVideosBySlot, _mobileVideosKey, value);
  Future<void> setWifiVideos(bool value) =>
      _setTypePreference(_wifiVideosBySlot, _wifiVideosKey, value);
  Future<void> setMobileFiles(bool value) =>
      _setTypePreference(_mobileFilesBySlot, _mobileFilesKey, value);
  Future<void> setWifiFiles(bool value) =>
      _setTypePreference(_wifiFilesBySlot, _wifiFilesKey, value);
  Future<void> setMobileNextAudio(bool value) =>
      _setTypePreference(_mobileAudioBySlot, _mobileAudioKey, value);
  Future<void> setWifiNextAudio(bool value) =>
      _setTypePreference(_wifiAudioBySlot, _wifiAudioKey, value);
  Future<void> setOtherHighResImages(bool value) =>
      _setTypePreference(_otherHighResImagesBySlot, _otherImagesKey, value);
  Future<void> setOtherVideos(bool value) =>
      _setTypePreference(_otherVideosBySlot, _otherVideosKey, value);
  Future<void> setOtherFiles(bool value) =>
      _setTypePreference(_otherFilesBySlot, _otherFilesKey, value);
  Future<void> setOtherNextAudio(bool value) =>
      _setTypePreference(_otherAudioBySlot, _otherAudioKey, value);

  Future<void> resetRecommended() async {
    final slot = _client.activeSlot;
    _mobileHighResImagesBySlot[slot] = false;
    _wifiHighResImagesBySlot[slot] = true;
    _mobileVideosBySlot[slot] = true;
    _wifiVideosBySlot[slot] = true;
    _mobileFilesBySlot[slot] = true;
    _wifiFilesBySlot[slot] = true;
    _mobileAudioBySlot[slot] = false;
    _wifiAudioBySlot[slot] = true;
    _otherHighResImagesBySlot[slot] = true;
    _otherVideosBySlot[slot] = true;
    _otherFilesBySlot[slot] = true;
    _otherAudioBySlot[slot] = true;
    final prefs = _prefs;
    if (prefs != null) {
      await Future.wait([
        prefs.setBool(_slotKey(_mobileKey, slot), false),
        prefs.setBool(_slotKey(_wifiKey, slot), true),
        prefs.setBool(_slotKey(_mobileVideosKey, slot), true),
        prefs.setBool(_slotKey(_wifiVideosKey, slot), true),
        prefs.setBool(_slotKey(_mobileFilesKey, slot), true),
        prefs.setBool(_slotKey(_wifiFilesKey, slot), true),
        prefs.setBool(_slotKey(_mobileAudioKey, slot), false),
        prefs.setBool(_slotKey(_wifiAudioKey, slot), true),
        prefs.setBool(_slotKey(_otherImagesKey, slot), true),
        prefs.setBool(_slotKey(_otherVideosKey, slot), true),
        prefs.setBool(_slotKey(_otherFilesKey, slot), true),
        prefs.setBool(_slotKey(_otherAudioKey, slot), true),
      ]);
    }
    notifyListeners();
    await apply(accountSlot: slot);
  }

  Future<void> clearSlot(int slot) async {
    _mobileHighResImagesBySlot.remove(slot);
    _wifiHighResImagesBySlot.remove(slot);
    _mobileVideosBySlot.remove(slot);
    _wifiVideosBySlot.remove(slot);
    _mobileFilesBySlot.remove(slot);
    _wifiFilesBySlot.remove(slot);
    _mobileAudioBySlot.remove(slot);
    _wifiAudioBySlot.remove(slot);
    _otherHighResImagesBySlot.remove(slot);
    _otherVideosBySlot.remove(slot);
    _otherFilesBySlot.remove(slot);
    _otherAudioBySlot.remove(slot);
    _applyTails.remove(slot);
    _applyingSlots.remove(slot);
    final prefs = _prefs;
    if (prefs == null) return;
    await Future.wait([
      prefs.remove(_slotKey(_mobileKey, slot)),
      prefs.remove(_slotKey(_wifiKey, slot)),
      prefs.remove(_slotKey(_mobileVideosKey, slot)),
      prefs.remove(_slotKey(_wifiVideosKey, slot)),
      prefs.remove(_slotKey(_mobileFilesKey, slot)),
      prefs.remove(_slotKey(_wifiFilesKey, slot)),
      prefs.remove(_slotKey(_mobileAudioKey, slot)),
      prefs.remove(_slotKey(_wifiAudioKey, slot)),
      prefs.remove(_slotKey(_otherImagesKey, slot)),
      prefs.remove(_slotKey(_otherVideosKey, slot)),
      prefs.remove(_slotKey(_otherFilesKey, slot)),
      prefs.remove(_slotKey(_otherAudioKey, slot)),
    ]);
  }

  Future<void> setMobileHighResImages(bool value) async {
    final slot = _client.activeSlot;
    _loadSlot(slot);
    if (mobileHighResImages == value) return;
    final previous = mobileHighResImages;
    _mobileHighResImagesBySlot[slot] = value;
    notifyListeners();
    // 持久化尽力而为：失败不回滚 UI（下次启动仍以 TDLib 结果对齐）。
    try {
      await _prefs?.setBool(_slotKey(_mobileKey, slot), value);
    } catch (_) {}
    try {
      await apply(accountSlot: slot);
    } catch (_) {
      _mobileHighResImagesBySlot[slot] = previous;
      try {
        await _prefs?.setBool(_slotKey(_mobileKey, slot), previous);
      } catch (_) {}
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setWifiHighResImages(bool value) async {
    final slot = _client.activeSlot;
    _loadSlot(slot);
    if (wifiHighResImages == value) return;
    final previous = wifiHighResImages;
    _wifiHighResImagesBySlot[slot] = value;
    notifyListeners();
    try {
      await _prefs?.setBool(_slotKey(_wifiKey, slot), value);
    } catch (_) {}
    try {
      await apply(accountSlot: slot);
    } catch (_) {
      _wifiHighResImagesBySlot[slot] = previous;
      try {
        await _prefs?.setBool(_slotKey(_wifiKey, slot), previous);
      } catch (_) {}
      notifyListeners();
      rethrow;
    }
  }

  Future<void> apply({int? accountSlot}) async {
    final slot = accountSlot ?? _client.activeSlot;
    final previous = _applyTails[slot] ?? Future<void>.value();
    final next = previous.catchError((_) {}).then((_) async {
      _applyingSlots.add(slot);
      notifyListeners();
      _loadSlot(slot);
      try {
        await Future.wait([
          _setForNetwork(
            slot,
            'networkTypeMobile',
            _mobileHighResImagesBySlot[slot] ?? false,
            videosEnabled: _mobileVideosBySlot[slot] ?? true,
            filesEnabled: _mobileFilesBySlot[slot] ?? true,
            preloadNextAudio: _mobileAudioBySlot[slot] ?? false,
          ),
          _setForNetwork(
            slot,
            'networkTypeWiFi',
            _wifiHighResImagesBySlot[slot] ?? true,
            videosEnabled: _wifiVideosBySlot[slot] ?? true,
            filesEnabled: _wifiFilesBySlot[slot] ?? true,
            preloadNextAudio: _wifiAudioBySlot[slot] ?? true,
          ),
          _setForNetwork(
            slot,
            'networkTypeOther',
            _otherHighResImagesBySlot[slot] ?? true,
            videosEnabled: _otherVideosBySlot[slot] ?? true,
            filesEnabled: _otherFilesBySlot[slot] ?? true,
            preloadNextAudio: _otherAudioBySlot[slot] ?? true,
          ),
        ]);
      } finally {
        _applyingSlots.remove(slot);
        notifyListeners();
      }
    });
    _applyTails[slot] = next;
    await next;
    if (identical(_applyTails[slot], next)) _applyTails.remove(slot);
  }

  Future<void> _setForNetwork(
    int slot,
    String networkType,
    bool enabled, {
    required bool videosEnabled,
    required bool filesEnabled,
    required bool preloadNextAudio,
  }) async {
    final clientId = _client.clientId(slot);
    if (clientId == null) return;
    final type = {'@type': networkType};
    Map<String, dynamic> current;
    try {
      final presets = await _client.queryTo({
        '@type': 'getAutoDownloadSettingsPresets',
      }, clientId);
      final preset =
          presets[networkType == 'networkTypeMobile' ? 'medium' : 'high'];
      current = preset is Map
          ? Map<String, dynamic>.from(preset)
          : _recommendedSettings(enabled, networkType: networkType);
    } catch (_) {
      current = _recommendedSettings(enabled, networkType: networkType);
    }
    final settings = mergeAutoDownloadSettings(
      current: current,
      highResolutionPhotos: enabled,
      networkType: networkType,
      videosEnabled: videosEnabled,
      filesEnabled: filesEnabled,
      preloadNextAudio: preloadNextAudio,
    );
    await _client.queryTo({
      '@type': 'setAutoDownloadSettings',
      'type': type,
      'settings': settings,
    }, clientId);
  }

  Map<String, dynamic> _recommendedSettings(
    bool enabled, {
    required String networkType,
  }) {
    final mobile = networkType == 'networkTypeMobile';
    return {
      '@type': 'autoDownloadSettings',
      'is_auto_download_enabled': true,
      'max_photo_file_size': enabled ? _highResPhotoLimit : (1 * 1024 * 1024),
      'max_video_file_size': mobile ? 16 * 1024 * 1024 : 64 * 1024 * 1024,
      'max_other_file_size': mobile ? 8 * 1024 * 1024 : 32 * 1024 * 1024,
      'video_upload_bitrate': 128 * 1024,
      'preload_large_videos': false,
      'preload_next_audio': !mobile,
      'preload_stories': false,
      'use_less_data_for_calls': false,
    };
  }

  @override
  void dispose() {
    unawaited(_readySub?.cancel());
    unawaited(_activeSub?.cancel());
    _readySub = null;
    _activeSub = null;
    super.dispose();
  }
}
