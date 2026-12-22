import 'dart:io';

import 'package:geolocator/geolocator.dart';

import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import 'live_location_strings.dart';

// geolocator_windows 0.2.5 serializes time_t seconds, while Position.fromMap
// expects milliseconds. Leave already-correct native timestamps unchanged.
DateTime normalizeLiveTimestamp(DateTime raw, {required bool windows}) {
  if (!windows || raw.toUtc().year != 1970) return raw;
  return DateTime.fromMillisecondsSinceEpoch(
    raw.millisecondsSinceEpoch * 1000,
    isUtc: true,
  );
}

enum LiveLocationAccess { granted, paused, revoked }

class LiveLocationFix {
  const LiveLocationFix(
    this.latitude,
    this.longitude,
    this.accuracy, [
    this.timestamp,
  ]);

  factory LiveLocationFix.from(Position p) => LiveLocationFix(
    p.latitude,
    p.longitude,
    p.accuracy,
    normalizeLiveTimestamp(p.timestamp, windows: Platform.isWindows),
  );

  final double latitude, longitude, accuracy;
  final DateTime? timestamp;

  bool usable(DateTime now) =>
      latitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.isFinite &&
      longitude.abs() <= 180 &&
      (timestamp == null || now.difference(timestamp!).inSeconds.abs() < 120);

  TdObject payload(int period, {int radius = 0}) => {
    '@type': 'liveLocation',
    'live_period': period,
    'heading': 0,
    'proximity_alert_radius': radius,
    'location': {
      '@type': 'location',
      'latitude': latitude,
      'longitude': longitude,
      'horizontal_accuracy': accuracy.isFinite && accuracy > 0 ? accuracy : 0,
    },
  };
}

/// Permission requests belong exclusively to a user-initiated picker action.
/// Recovery, background fixes and stop retries must never prompt.
class LiveLocationDevice {
  const LiveLocationDevice();

  Future<LiveLocationAccess> check() async {
    // On Windows checkPermission calls RequestAccessAsync. Keep that request
    // in the visible picker. Background code only reads the Geolocator status.
    if (Platform.isWindows) {
      return await Geolocator.isLocationServiceEnabled()
          ? LiveLocationAccess.granted
          : LiveLocationAccess.revoked;
    }
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return LiveLocationAccess.revoked;
    }
    if ((permission == LocationPermission.whileInUse ||
            permission == LocationPermission.always) &&
        await Geolocator.isLocationServiceEnabled()) {
      return LiveLocationAccess.granted;
    }
    return LiveLocationAccess.paused;
  }

  Future<LiveLocationFix> current() async => LiveLocationFix.from(
    await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 15),
      ),
    ),
  );

  Stream<LiveLocationFix> watch() {
    const accuracy = LocationAccuracy.high;
    final LocationSettings settings;
    if (Platform.isAndroid) {
      settings = AndroidSettings(
        accuracy: accuracy,
        intervalDuration: const Duration(seconds: 15),
        foregroundNotificationConfig: ForegroundNotificationConfig(
          notificationChannelName: AppStrings.t(AppStringKeys.navoLiveLocation),
          notificationTitle: 'Navo',
          notificationText: LiveLocationStrings.current.sharing,
          setOngoing: true,
        ),
      );
    } else if (Platform.isIOS || Platform.isMacOS) {
      settings = AppleSettings(
        accuracy: accuracy,
        allowBackgroundLocationUpdates: Platform.isIOS,
        showBackgroundLocationIndicator: Platform.isIOS,
      );
    } else {
      settings = const LocationSettings(accuracy: accuracy);
    }
    return Geolocator.getPositionStream(
      locationSettings: settings,
    ).map(LiveLocationFix.from);
  }
}
