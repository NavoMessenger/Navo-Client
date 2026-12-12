import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Runner disables Xcode split debug dylib in every app configuration', () {
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect('ENABLE_DEBUG_DYLIB = NO;'.allMatches(project).length, 3);
  });
}
