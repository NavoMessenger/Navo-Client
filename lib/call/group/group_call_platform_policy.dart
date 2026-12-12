import 'package:flutter/foundation.dart';

const groupCallBuildFlags = <TargetPlatform, bool>{
  TargetPlatform.macOS: bool.fromEnvironment(
    'NAVO_GROUP_CALLS_MACOS',
    defaultValue: true,
  ),
  TargetPlatform.iOS: bool.fromEnvironment(
    'NAVO_GROUP_CALLS_IOS',
    defaultValue: true,
  ),
  TargetPlatform.android: bool.fromEnvironment(
    'NAVO_GROUP_CALLS_ANDROID',
    defaultValue: true,
  ),
  TargetPlatform.windows: bool.fromEnvironment(
    'NAVO_GROUP_CALLS_WINDOWS',
    defaultValue: true,
  ),
};

bool groupCallsEnabledForPlatform(
  TargetPlatform platform, {
  Map<TargetPlatform, bool> flags = groupCallBuildFlags,
}) => groupCallBuildFlags.containsKey(platform) && flags[platform] == true;
