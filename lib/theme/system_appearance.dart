import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'glass_profile.dart';

/// Per-engine system preference bridge. Never writes the user's chosen preset.
class SystemAppearance extends ChangeNotifier with WidgetsBindingObserver {
  SystemAppearance._();
  static final shared = SystemAppearance._();
  static const channel = MethodChannel('navo/system_appearance');
  bool reduceTransparency = false;
  bool reduceMotion = false;
  bool highContrast = false;
  bool _started = false;

  Future<void> initialize() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.macOS)
      return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _apply(call.arguments);
    });
    await refresh();
  }

  Future<void> refresh() async {
    try {
      _apply(
        await channel
            .invokeMethod<Object?>('read')
            .timeout(const Duration(seconds: 1)),
      );
    } on TimeoutException {
      // A delayed native registration cannot hold the first frame hostage.
    } on MissingPluginException {
      // Other platforms retain Flutter's accessibility and quality policies.
    } on PlatformException {
      // A temporarily unavailable engine must retain the last known settings.
    }
  }

  void _apply(Object? value) {
    if (value is! Map) return;
    final transparency = value['reduceTransparency'] == true;
    final motion = value['reduceMotion'] == true;
    final contrast = value['highContrast'] == true;
    if (transparency == reduceTransparency &&
        motion == reduceMotion &&
        contrast == highContrast)
      return;
    reduceTransparency = transparency;
    reduceMotion = motion;
    highContrast = contrast;
    notifyListeners();
  }

  GlassStyleSnapshot resolve(GlassStyleSnapshot style) =>
      reduceTransparency || highContrast
      ? GlassStyleSnapshot.reduced(style.tint)
      : style;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      unawaited(refresh());
    }
  }
}

/// Supplies native changes to all descendants, including package-owned controls.
class SystemAppearanceMedia extends StatelessWidget {
  const SystemAppearanceMedia({super.key, this.data, required this.child});
  final MediaQueryData? data;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: SystemAppearance.shared,
    child: child,
    builder: (context, child) {
      final media = data ?? MediaQuery.of(context);
      final system = SystemAppearance.shared;
      return MediaQuery(
        data: media.copyWith(
          disableAnimations: media.disableAnimations || system.reduceMotion,
          highContrast: media.highContrast || system.highContrast,
        ),
        child: child!,
      );
    },
  );
}
