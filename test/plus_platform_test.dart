import 'package:flutter_test/flutter_test.dart';
import 'package:navo/plus/plus_platform.dart';

void main() {
  test('iOS and macOS both use the Apple Store purchase path', () {
    expect(isAppleStoreTarget(isIOS: true, isMacOS: false), isTrue);
    expect(isAppleStoreTarget(isIOS: false, isMacOS: true), isTrue);
    expect(isAppleStoreTarget(isIOS: false, isMacOS: false), isFalse);
  });
}
