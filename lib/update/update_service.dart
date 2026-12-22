import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_version.dart';
import 'distribution.dart';
import 'platform_updates.dart';
import 'release.dart';

enum UpdateState {
  idle,
  managed,
  checking,
  latest,
  available,
  downloading,
  ready,
  opening,
  failed,
}

bool mayPrompt(
  Release release, {
  required String? skipped,
  required String? laterId,
  required int until,
  required int now,
}) =>
    release.required ||
    release.ready ||
    release.resume ||
    (!(release.skippable && skipped == release.id) &&
        (laterId != release.id || now >= until));

Future<Release> _restore(String raw, String channel) {
  final parts = raw.split('.');
  return Release.verify(base64Decode(parts.first), parts.last, channel);
}

class UpdateService extends ChangeNotifier {
  static final shared = UpdateService._();
  UpdateService._();

  final _recorders = <Object>{};
  bool get isRecording => _recorders.isNotEmpty;
  void recording(Object owner, bool active) {
    if (active) {
      _recorders.add(owner);
    } else {
      _recorders.remove(owner);
    }
  }

  final badge = ValueNotifier<String?>(null);
  Distribution? source;
  String? get channel => source?.id;
  AppVersion? installed;
  Release? release;
  UpdateState state = UpdateState.idle;
  bool wifi = false;
  bool pending = false;
  double progress = 0;
  File? _file;
  Transfer? _transfer;
  bool _auto = false;
  bool _checking = false;
  SharedPreferences? _prefs;
  StreamSubscription<List<ConnectivityResult>>? _network;
  String? _presented;
  int _presentedAt = 0;
  int _retryAt = 0;
  bool _cacheRead = false;
  bool _cleaned = false;
  String? _autoAttempt;
  DateTime? lastCheck;
  bool get busy =>
      _checking || _transfer != null || state == UpdateState.opening;
  bool get canDownload =>
      channel != null && suffixes.containsKey(channel) && channel != 'macos';
  String get _key => 'updates.$channel';
  int get _now => DateTime.now().millisecondsSinceEpoch;

  void _set(UpdateState next) {
    state = next;
    notifyListeners();
  }

  bool _newer(Release update) => newer(
    update.version,
    installed!.version,
    build: update.build,
    current: int.tryParse(installed!.buildNumber) ?? 0,
  );

  Future<Directory> _directory() async {
    final root = Platform.isWindows
        ? await getApplicationSupportDirectory()
        : await getTemporaryDirectory();
    return Directory('${root.path}/navo-updates');
  }

  Future<void> _clean(Directory dir, Release? update) async {
    if (!await dir.exists()) return;
    await for (final old in dir.list(followLinks: false)) {
      final name = old.uri.pathSegments.last;
      if (old is! File ||
          name == update?.name ||
          name == '${update?.name}.part' ||
          !name.startsWith('navo-')) {
        continue;
      }
      try {
        await old.delete();
      } on IOException {
        // An installer may still be open.
      }
    }
  }

  Future<void> _offer(Release? update, {required bool manual}) async {
    if (release?.id != update?.id || release?.hash != update?.hash) {
      _file = null;
      progress = 0;
    }
    if (canDownload && !_cleaned) {
      _cleaned = true;
      try {
        final dir = await _directory();
        await _clean(dir, update);
        if (update != null) {
          final existing = File('${dir.path}/${update.name}');
          if (await existing.exists() &&
              await existing.length() == update.size &&
              await validFile(existing, update)) {
            _file = existing;
          }
        }
      } catch (_) {
        // A cache miss must not block a signed offer.
      }
    }
    release = update;
    final prefs = _prefs!;
    final skip = prefs.getString('$_key.skip');
    pending =
        update != null &&
        (!manual || update.required) &&
        (_presented != update.id ||
            _now - _presentedAt >= daily.inMilliseconds) &&
        mayPrompt(
          update,
          skipped: skip,
          laterId: prefs.getString('$_key.later'),
          until: prefs.getInt('$_key.until') ?? 0,
          now: _now,
        );
    badge.value = update == null || (update.skippable && skip == update.id)
        ? null
        : update.label;
    _set(
      update == null
          ? UpdateState.latest
          : _file != null || update.ready
          ? UpdateState.ready
          : UpdateState.available,
    );
  }

  void _setSource(Distribution next) {
    if (source == next) return;
    source = next;
    // A restored Store license may hit the daily cache immediately. Never
    // keep the previous channel's status when skipping the network check.
    state = UpdateState.idle;
    release = null;
    badge.value = null;
    lastCheck = null;
    _file = null;
    _cacheRead = _cleaned = pending = false;
    _presented = _autoAttempt = null;
    progress = 0;
    _retryAt = 0;
  }

  Future<void> check({bool manual = false, bool refreshStore = false}) async {
    if (busy || (!manual && !refreshStore && _now < _retryAt)) return;
    _checking = true;
    if (manual) _set(UpdateState.checking);
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      installed ??= await AppVersion.load();
      // Recheck store entitlement when requested or due. No native queries
      // or network traffic on normal foreground transitions within the TTL.
      if (source == null ||
          source == Distribution.unknown ||
          manual ||
          (Platform.isWindows &&
              (source == Distribution.msixUnverified ||
                  source == Distribution.microsoft) &&
              (lastCheck == null ||
                  DateTime.now().difference(lastCheck!) >= daily))) {
        try {
          _setSource(await distribution());
        } on PlatformException {
          _setSource(Distribution.unknown);
        } on MissingPluginException {
          _setSource(Distribution.unknown);
        } on HttpException {
          _setSource(Distribution.unknown);
        }
      }
      if (!source!.canCheck) {
        if (source == Distribution.msixUnverified ||
            source == Distribution.unknown) {
          _retryAt = _now + const Duration(hours: 1).inMilliseconds;
        }
        _set(UpdateState.managed);
        return;
      }
      final target = source!.id;
      wifi = prefs.getBool('updates.wifi') ?? false;
      final direct = source!.direct;
      final last = prefs.getInt('$_key.checked') ?? 0;
      if (last > 0) lastCheck = DateTime.fromMillisecondsSinceEpoch(last);
      if (direct && !_cacheRead) {
        _cacheRead = true;
        final raw = prefs.getString('$_key.cache');
        if (raw != null) {
          try {
            final cached = await Isolate.run(() => _restore(raw, target));
            await _offer(_newer(cached) ? cached : null, manual: manual);
          } catch (_) {
            await prefs.remove('$_key.cache');
          }
        }
      }
      final elapsed = _now - last;
      if (!manual &&
          !refreshStore &&
          elapsed >= 0 &&
          elapsed < daily.inMilliseconds &&
          (direct ||
              release != null ||
              prefs.getBool('$_key.hasUpdate') != true)) {
        if (state == UpdateState.idle) _set(UpdateState.latest);
        return;
      }
      _set(UpdateState.checking);
      Release? next;
      if (direct) {
        final feed = await Isolate.run(() => fetchFeed(target));
        if (_newer(feed.release)) next = feed.release;
        await prefs.setString('$_key.cache', feed.cache);
      } else {
        try {
          next = await checkStore(target, installed!);
        } on PlatformException catch (error) {
          if (target != 'play' || error.code != 'playNotOwned') rethrow;
          _setSource(Distribution.playListing);
          _set(UpdateState.managed);
          return;
        }
        await prefs.setBool('$_key.hasUpdate', next != null);
      }
      lastCheck = DateTime.now();
      await prefs.setInt('$_key.checked', lastCheck!.millisecondsSinceEpoch);
      if (next?.ready == true && release?.ready != true) _presented = null;
      _retryAt = 0;
      await _offer(next, manual: manual);
    } catch (_) {
      _retryAt = _now + const Duration(hours: 1).inMilliseconds;
      _set(UpdateState.failed);
    } finally {
      _checking = false;
      notifyListeners();
    }
  }

  void presented() {
    pending = false;
    _presented = release?.id;
    _presentedAt = _now;
  }

  Future<void> defer({bool skip = false}) async {
    final update = release;
    if (update == null || update.required) return;
    presented();
    if (skip && update.skippable) {
      badge.value = null;
      cancel();
      await _prefs!.setString('$_key.skip', update.id);
    } else {
      await _prefs!.setString('$_key.later', update.id);
      await _prefs!.setInt('$_key.until', _now + daily.inMilliseconds);
    }
  }

  Future<void> setWifi(bool value) async {
    wifi = value;
    if (!value && _auto) cancel();
    _autoAttempt = null;
    notifyListeners();
    await _prefs?.setBool('updates.wifi', value);
    if (value) await autoDownload();
  }

  static bool _wifiOnly(List<ConnectivityResult> types) =>
      types.contains(ConnectivityResult.wifi) &&
      !types.contains(ConnectivityResult.mobile);

  Future<void> autoDownload() async {
    if (!wifi ||
        !canDownload ||
        busy ||
        release == null ||
        badge.value == null ||
        _autoAttempt == release!.id ||
        _file != null) {
      return;
    }
    try {
      if (_wifiOnly(await Connectivity().checkConnectivity()) &&
          wifi &&
          !busy &&
          badge.value != null) {
        _autoAttempt = release?.id;
        await download(automatic: true);
      }
    } catch (_) {
      // No reliable Wi-Fi signal means no automatic transfer.
    }
  }

  void cancel() {
    _transfer?.cancel();
  }

  Future<void> download({bool automatic = false}) async {
    final update = release;
    if (busy || update == null || !update.downloadable) return;
    final transfer = _transfer = Transfer();
    _auto = automatic;
    progress = 0;
    _set(UpdateState.downloading);
    try {
      if (automatic) {
        _network = Connectivity().onConnectivityChanged.listen((types) {
          if (!_wifiOnly(types)) transfer.cancel();
        }, onError: (_) => transfer.cancel());
      }
      final dir = await _directory();
      await _clean(dir, update);
      if (transfer.cancelled) throw const HttpException('Cancelled');
      _file = await transfer.download(update, dir, (bytes) {
        progress = bytes / update.size;
        notifyListeners();
      });
      _set(UpdateState.ready);
    } catch (_) {
      _set(transfer.cancelled ? UpdateState.available : UpdateState.failed);
    } finally {
      await _network?.cancel();
      _network = null;
      _transfer = null;
      _auto = false;
      notifyListeners();
    }
  }

  Future<void> action() async {
    if (busy) return;
    final update = release;
    if (update == null) return check(manual: true);
    if (update.downloadable && _file == null) return download();
    _set(UpdateState.opening);
    try {
      if (update.downloadable &&
          (!await _file!.exists() || !await validFile(_file!, update))) {
        _file = null;
        throw const FormatException('Package changed');
      }
      await openUpdate(update, _file, () => _set(UpdateState.failed));
      if (state == UpdateState.opening) {
        _set(
          _file != null || update.ready
              ? UpdateState.ready
              : UpdateState.available,
        );
      }
    } catch (_) {
      _set(UpdateState.failed);
    }
  }
}
