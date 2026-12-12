import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_promotion_policy.dart';

void main() {
  test('proxy bot promotion is hidden on Apple platforms', () {
    expect(shouldShowProxyBotPromotion(TargetPlatform.iOS), isFalse);
    expect(shouldShowProxyBotPromotion(TargetPlatform.macOS), isFalse);
  });

  test('proxy bot promotion remains visible on Android and Windows', () {
    expect(shouldShowProxyBotPromotion(TargetPlatform.android), isTrue);
    expect(shouldShowProxyBotPromotion(TargetPlatform.windows), isTrue);
  });
}
