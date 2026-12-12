import 'package:flutter/foundation.dart';

/// The referral-style proxy promotion is excluded from Apple builds.
bool shouldShowProxyBotPromotion(TargetPlatform platform) {
  return platform != TargetPlatform.iOS && platform != TargetPlatform.macOS;
}
