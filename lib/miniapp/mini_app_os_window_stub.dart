//
//  mini_app_os_window_stub.dart
//

Future<void> miniAppOsWindowConfigure({
  required double width,
  required double height,
  String title = '',
}) async {}

Future<void> miniAppOsWindowSetExpanded(bool expanded) async {}

Future<void> miniAppOsWindowClose() async {}

Future<bool> miniAppOsWindowIsMaximized() async => false;
Future<void> miniAppOsFullscreen(bool enabled) async =>
    throw UnsupportedError("Fullscreen");
