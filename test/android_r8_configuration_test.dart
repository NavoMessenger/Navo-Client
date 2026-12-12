import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final build = File('android/app/build.gradle.kts').readAsStringSync();
  final rules = File('android/app/proguard-rules.pro').readAsStringSync();
  final verifier = File(
    'scripts/verify-android-release-optimization.sh',
  ).readAsStringSync();

  test('release enables R8 and optimized resource shrinking', () {
    expect(build, contains('isMinifyEnabled = true'));
    expect(build, contains('isShrinkResources = true'));
    expect(build, isNot(contains('android.enableR8.fullMode=false')));
  });

  test('JNI bridges are protected without disabling optimization globally', () {
    for (final package in <String>[
      'io.github.pytgcalls.**',
      'org.webrtc.**',
      'org.jni_zero.**',
      'com.mediadevkit.fvp.**',
    ]) {
      expect(rules, contains(package));
    }
    expect(rules, contains('native <methods>;'));
    expect(rules, isNot(contains('-dontshrink')));
    expect(rules, isNot(contains('-dontoptimize')));
    expect(rules, isNot(contains('-dontobfuscate')));
    expect(rules, isNot(contains('-keep class **')));
  });

  test('release verifier checks R8 metadata and build artifacts', () {
    expect(verifier, contains('BUNDLE-METADATA/com.android.tools/r8.json'));
    expect(verifier, contains('mapping.txt'));
    expect(verifier, contains('configuration.txt'));
    expect(verifier, contains('usage.txt'));
    expect(verifier, contains('resources.txt'));
    expect(verifier, contains('native-debug-symbols.zip'));
    expect(verifier, contains('startup'));
    expect(verifier, contains('sha256'));
    expect(verifier, contains('isOptimizedShrinkingEnabled'));
    expect(verifier, contains('isObfuscationEnabled'));
    expect(verifier, contains('NAVO_REQUIRE_STARTUP_PROFILE'));
  });
}
