import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_detach_policy.dart';

void main() {
  test('Android Activity detach retains the process-owned TDLib runtime', () {
    expect(shouldShutdownRuntimeOnDetach(TargetPlatform.android), isFalse);
  });

  test('other native platforms retain the orderly shutdown barrier', () {
    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      expect(
        shouldShutdownRuntimeOnDetach(platform),
        isTrue,
        reason: '$platform',
      );
    }
  });
}
