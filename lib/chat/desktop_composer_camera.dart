//
//  desktop_composer_camera.dart
//
//  Desktop camera support gate for the composer attach menu.
//  Capture UI lives in desktop_camera_capture_view.dart (camera + camera_desktop).
//

import 'dart:io';

abstract final class DesktopComposerCamera {
  static bool get isSupported => Platform.isMacOS || Platform.isWindows;
}
