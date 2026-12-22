import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:permission_handler/permission_handler.dart';

/// OS capabilities shared by direct calls, video chats and their views.
/// Native availability and participant broadcast rights remain runtime checks.
class CallDevicePolicy {
  const CallDevicePolicy(this.platform, {this.web = false});

  final TargetPlatform platform;
  final bool web;
  static CallDevicePolicy get current =>
      CallDevicePolicy(defaultTargetPlatform, web: kIsWeb);

  bool get mobile =>
      !web &&
      (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
  bool get desktop =>
      !web &&
      (platform == TargetPlatform.macOS || platform == TargetPlatform.windows);
  bool get nativeMedia => mobile || desktop;
  bool get screenSharing => nativeMedia;
  static const mobileScreen = 'mobile';
  bool get cameraSelection => desktop;
  bool get cameraFlip => mobile;
  bool get speakerToggle => mobile;
  bool get androidVideoView => !web && platform == TargetPlatform.android;
  bool get nativePermissions => !web && platform == TargetPlatform.macOS;
  int get remoteVideoLimit => desktop ? 9 : 4;

  /// Losing focus is not suspension: this also covers permission sheets and
  /// moving between a desktop main window and its independent call window.
  bool? backgroundFor(AppLifecycleState state) {
    if (!mobile || state == AppLifecycleState.inactive) return null;
    return state != AppLifecycleState.resumed;
  }
}

/// macOS capture owns its permission bridge. Windows' desktop API checks
/// privacy/access when opening the device; permission_handler also returns
/// granted unconditionally there, so it cannot prove capture succeeded.
Future<bool> requestCallCapturePermission(
  Permission permission, {
  required Future<bool> Function(String kind) nativeRequest,
  CallDevicePolicy? policy,
}) async {
  final device = policy ?? CallDevicePolicy.current;
  if (!device.nativeMedia) return false;
  try {
    if (device.nativePermissions) {
      return await nativeRequest(
        permission == Permission.microphone ? 'microphone' : 'camera',
      );
    }
    if (device.platform == TargetPlatform.windows) return true;
    return (await permission.request()).isGranted;
  } catch (_) {
    return false;
  }
}
