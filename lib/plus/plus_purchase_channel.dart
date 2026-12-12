import 'dart:io';

import '../config/telemetry_config.dart';

enum PlusPurchaseChannel { appStore, googlePlay, hisouBot, unavailable }

PlusPurchaseChannel currentPlusPurchaseChannel({
  bool? ios,
  bool? macos,
  bool? android,
  bool? windows,
  String? storeChannel,
}) {
  if (ios ?? Platform.isIOS) return PlusPurchaseChannel.appStore;
  if (macos ?? Platform.isMacOS) return PlusPurchaseChannel.appStore;
  if (windows ?? Platform.isWindows) return PlusPurchaseChannel.hisouBot;
  if (android ?? Platform.isAndroid) {
    return (storeChannel ?? TelemetryConfig.storeChannel) == 'play'
        ? PlusPurchaseChannel.googlePlay
        : PlusPurchaseChannel.hisouBot;
  }
  return PlusPurchaseChannel.unavailable;
}

String? externalCheckoutChannel(PlusPurchaseChannel channel) {
  if (channel != PlusPurchaseChannel.hisouBot) return null;
  if (Platform.isWindows) return 'windows';
  if (Platform.isAndroid && TelemetryConfig.storeChannel != 'play') {
    return 'android_non_play';
  }
  return null;
}
