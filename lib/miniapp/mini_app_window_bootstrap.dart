//
//  mini_app_window_bootstrap.dart
//
//  Conditional entry for desktop Mini App secondary windows.
//

export 'mini_app_window_bootstrap_stub.dart'
    if (dart.library.io) 'mini_app_window_bootstrap_io.dart';
