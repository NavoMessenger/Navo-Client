import 'dart:io';

import 'package:flutter/services.dart';

enum GooglePlayServicesStatus {
  available,
  missing,
  updateRequired,
  disabled,
  updating,
  invalid,
  unavailable,
  unknown,
}

class GooglePlayServicesAvailability {
  const GooglePlayServicesAvailability({
    required this.status,
    required this.available,
    required this.userResolvable,
  });

  final GooglePlayServicesStatus status;
  final bool available;
  final bool userResolvable;
}

GooglePlayServicesStatus googlePlayServicesStatusFromValue(Object? value) =>
    switch (value?.toString()) {
      'available' => GooglePlayServicesStatus.available,
      'missing' => GooglePlayServicesStatus.missing,
      'update_required' => GooglePlayServicesStatus.updateRequired,
      'disabled' => GooglePlayServicesStatus.disabled,
      'updating' => GooglePlayServicesStatus.updating,
      'invalid' => GooglePlayServicesStatus.invalid,
      'unavailable' => GooglePlayServicesStatus.unavailable,
      _ => GooglePlayServicesStatus.unknown,
    };

abstract final class GooglePlayServices {
  static const _channel = MethodChannel('navo/google_play_services');

  static Future<GooglePlayServicesAvailability> availability() async {
    if (!Platform.isAndroid) {
      return const GooglePlayServicesAvailability(
        status: GooglePlayServicesStatus.unavailable,
        available: false,
        userResolvable: false,
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'availability',
      );
      final status = googlePlayServicesStatusFromValue(raw?['status']);
      return GooglePlayServicesAvailability(
        status: status,
        available: raw?['available'] == true,
        userResolvable: raw?['userResolvable'] == true,
      );
    } on PlatformException {
      return const GooglePlayServicesAvailability(
        status: GooglePlayServicesStatus.unknown,
        available: false,
        userResolvable: false,
      );
    }
  }
}
