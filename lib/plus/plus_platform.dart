import 'dart:io';

bool isAppleStoreTarget({required bool isIOS, required bool isMacOS}) =>
    isIOS || isMacOS;

/// Whether the current build uses Apple's App Store / StoreKit purchase path.
bool get isAppleStorePlatform =>
    isAppleStoreTarget(isIOS: Platform.isIOS, isMacOS: Platform.isMacOS);
