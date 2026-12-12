import 'package:flutter/widgets.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';

import 'startup_trace.dart';

enum StartupSplashState { idle, preserved, released }

enum StartupSplashReleaseReason { rootTreeReady, bootstrapError }

typedef NativeSplashPreserver = void Function(WidgetsBinding binding);
typedef NativeSplashRemover = void Function();

void _preserveNativeSplash(WidgetsBinding binding) {
  FlutterNativeSplash.preserve(widgetsBinding: binding);
}

void _removeNativeSplash() {
  FlutterNativeSplash.remove();
}

/// Owns the native splash lifecycle for the main Flutter engine.
///
/// Route widgets must never call flutter_native_splash directly. The root gate
/// releases the deferred first frame after whichever initial route won the
/// redirect policy has built. Desktop auxiliary engines branch before this
/// coordinator is used.
class StartupSplashCoordinator {
  StartupSplashCoordinator({
    this.preserveNative = _preserveNativeSplash,
    this.removeNative = _removeNativeSplash,
  });

  static final StartupSplashCoordinator shared = StartupSplashCoordinator();

  @visibleForTesting
  final NativeSplashPreserver preserveNative;
  @visibleForTesting
  final NativeSplashRemover removeNative;

  StartupSplashState _state = StartupSplashState.idle;

  StartupSplashState get state => _state;

  bool preserve(WidgetsBinding binding) {
    if (_state != StartupSplashState.idle) return false;
    preserveNative(binding);
    _state = StartupSplashState.preserved;
    StartupTrace.shared.record('splash_preserved');
    return true;
  }

  bool release(StartupSplashReleaseReason reason) {
    if (_state != StartupSplashState.preserved) return false;
    removeNative();
    _state = StartupSplashState.released;
    StartupTrace.shared.record('splash_released', {'reason': reason.name});
    return true;
  }
}

/// Releases the native splash after the complete root tree has built once.
///
/// A post-frame callback still runs while engine frame submission is deferred,
/// which is the boundary expected by flutter_native_splash's preserve/remove
/// contract. Rebuilds and account-router replacement reuse the same coordinator
/// and therefore cannot release twice.
class StartupSplashReleaseGate extends StatefulWidget {
  const StartupSplashReleaseGate({
    super.key,
    required this.child,
    this.coordinator,
    this.reason = StartupSplashReleaseReason.rootTreeReady,
  });

  final Widget child;
  final StartupSplashCoordinator? coordinator;
  final StartupSplashReleaseReason reason;

  @override
  State<StartupSplashReleaseGate> createState() =>
      _StartupSplashReleaseGateState();
}

class _StartupSplashReleaseGateState extends State<StartupSplashReleaseGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      (widget.coordinator ?? StartupSplashCoordinator.shared).release(
        widget.reason,
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
