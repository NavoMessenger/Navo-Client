import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native status labels remain platform-specific; they are not temperatures.
@immutable
class ThermalSnapshot {
  const ThermalSnapshot({
    required this.supported,
    this.status,
    this.deviceModel,
    this.osVersion,
  });
  final bool supported;
  final String? status;
  final String? deviceModel;
  final String? osVersion;
  static const _channel = MethodChannel('navo/thermal');
  static Future<ThermalSnapshot> sample() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return const ThermalSnapshot(supported: false);
    }
    try {
      final result = await _channel
          .invokeMapMethod<String, dynamic>('snapshot')
          .timeout(const Duration(seconds: 2));
      return ThermalSnapshot(
        supported: result?['supported'] == true,
        status: result?['status'] as String?,
        deviceModel: result?['device_model'] as String?,
        osVersion: result?['os_version'] as String?,
      );
    } on TimeoutException {
      return const ThermalSnapshot(supported: false);
    } on MissingPluginException {
      return const ThermalSnapshot(supported: false);
    } on PlatformException {
      return const ThermalSnapshot(supported: false);
    }
  }
}
