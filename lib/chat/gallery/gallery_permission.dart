//
//  gallery_permission.dart
//
//  Photo-library permission state machine for the in-app gallery picker
//  (Android / iOS). Uses photo_manager's PermissionState so limited / partial
//  access is treated as usable (with a manage-selection affordance).
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:photo_manager/photo_manager.dart';

/// Outcome of checking / requesting album access for the in-app gallery.
enum GalleryAccess {
  /// Full library access.
  authorized,

  /// Limited / user-selected media only (iOS Limited Library, Android 14+).
  limited,

  /// User denied; may still show the system prompt again.
  denied,

  /// Permanently denied or restricted — must open system settings.
  permanentlyDenied,
}

const PermissionRequestOption _galleryRequestOption = PermissionRequestOption();

/// Maps [PermissionState] to our [GalleryAccess] enum.
GalleryAccess galleryAccessFromPermissionState(PermissionState state) {
  switch (state) {
    case PermissionState.authorized:
      return GalleryAccess.authorized;
    case PermissionState.limited:
      return GalleryAccess.limited;
    case PermissionState.restricted:
      return GalleryAccess.permanentlyDenied;
    case PermissionState.denied:
      return GalleryAccess.denied;
    case PermissionState.notDetermined:
      return GalleryAccess.denied;
  }
}

/// Whether [access] is enough to open the in-app gallery.
bool galleryAccessIsUsable(GalleryAccess access) =>
    access == GalleryAccess.authorized || access == GalleryAccess.limited;

/// Aggregates platform permission_handler flags into a permanent-deny signal.
///
/// Pure helper for tests: pass the relevant status values for the current OS.
bool isGalleryPermanentlyDeniedFromStatuses({
  required bool photosPermanentOrRestricted,
  required bool videosPermanentOrRestricted,
  required bool storagePermanent,
  required bool isIOS,
  required bool isAndroid,
}) {
  if (isIOS) return photosPermanentOrRestricted;
  if (isAndroid) {
    // API 33+: photos and/or videos. Either permanent → treat as permanent
    // so the UI offers Settings instead of a no-op system prompt.
    if (photosPermanentOrRestricted || videosPermanentOrRestricted) {
      return true;
    }
    // API ≤32 storage.
    if (storagePermanent) return true;
  }
  return false;
}

/// Cross-checks permission_handler when photo_manager reports a soft deny.
Future<bool> resolveGalleryPermanentlyDenied() async {
  final photos = await ph.Permission.photos.status;
  final videos = await ph.Permission.videos.status;
  final storage = await ph.Permission.storage.status;
  return isGalleryPermanentlyDeniedFromStatuses(
    photosPermanentOrRestricted:
        photos.isPermanentlyDenied || photos.isRestricted,
    videosPermanentOrRestricted:
        videos.isPermanentlyDenied || videos.isRestricted,
    storagePermanent: storage.isPermanentlyDenied,
    isIOS: Platform.isIOS,
    isAndroid: Platform.isAndroid,
  );
}

/// Current photo-library access without prompting (may still show a system
/// sheet on some Android versions when the status is unknown).
Future<GalleryAccess> checkGalleryAccess() async {
  await PhotoManager.setIgnorePermissionCheck(false);
  final state = await PhotoManager.getPermissionState(
    requestOption: _galleryRequestOption,
  );
  var access = galleryAccessFromPermissionState(state);
  if (access == GalleryAccess.denied &&
      await resolveGalleryPermanentlyDenied()) {
    access = GalleryAccess.permanentlyDenied;
  }
  return access;
}

/// Requests photo-library access. Returns the resulting [GalleryAccess].
Future<GalleryAccess> requestGalleryAccess() async {
  await PhotoManager.setIgnorePermissionCheck(false);
  final state = await PhotoManager.requestPermissionExtend();
  var access = galleryAccessFromPermissionState(state);
  if (!galleryAccessIsUsable(access) &&
      await resolveGalleryPermanentlyDenied()) {
    access = GalleryAccess.permanentlyDenied;
  }
  return access;
}

/// Ensures the caller can open the in-app gallery.
///
/// - Already authorized / limited → returns that status.
/// - Otherwise requests once; if still denied, returns denied /
///   permanentlyDenied for the UI to show a guide.
Future<GalleryAccess> ensureGalleryAccess() async {
  final current = await checkGalleryAccess();
  if (galleryAccessIsUsable(current)) return current;
  final requested = await requestGalleryAccess();
  if (galleryAccessIsUsable(requested)) return requested;
  if (requested == GalleryAccess.permanentlyDenied) {
    return GalleryAccess.permanentlyDenied;
  }
  if (await resolveGalleryPermanentlyDenied()) {
    return GalleryAccess.permanentlyDenied;
  }
  return GalleryAccess.denied;
}

/// Opens the limited-library picker (iOS) or system photo picker to expand
/// the selected set (Android 14+).
Future<void> presentLimitedGalleryPicker() {
  return PhotoManager.presentLimited(type: RequestType.common);
}

/// Opens the OS app-settings page so the user can grant photo access.
Future<bool> openGalleryAppSettings() => ph.openAppSettings();

/// Completes when the app next reaches [AppLifecycleState.resumed].
///
/// Used after opening system settings so we re-check permissions only once
/// the user returns. If already resumed, waits for the next pause→resume.
Future<void> waitForAppResume({
  Duration timeout = const Duration(minutes: 5),
}) {
  final completer = Completer<void>();
  late final AppLifecycleListener listener;
  Timer? timer;
  var sawNonResumed = false;

  void finish() {
    if (completer.isCompleted) return;
    timer?.cancel();
    listener.dispose();
    completer.complete();
  }

  listener = AppLifecycleListener(
    onStateChange: (state) {
      if (state != AppLifecycleState.resumed) {
        sawNonResumed = true;
        return;
      }
      // Ignore the immediate resumed we may already be in before Settings
      // actually covers the app; wait until we've left resumed at least once.
      if (!sawNonResumed) return;
      finish();
    },
  );

  timer = Timer(timeout, finish);
  return completer.future;
}
