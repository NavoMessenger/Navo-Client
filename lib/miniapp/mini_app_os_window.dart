//
//  mini_app_os_window.dart
//
//  Desktop OS window helpers for Mini App secondary windows.
//  Stub on non-desktop; real impl uses window_manager.
//

export 'mini_app_os_window_stub.dart'
    if (dart.library.io) 'mini_app_os_window_io.dart';
