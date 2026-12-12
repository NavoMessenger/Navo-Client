import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/process_memory_usage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/process_memory');
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  test('macOS reads physical footprint rather than RSS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'physicalFootprint');
          return 1500 << 20;
        });
    expect(await ProcessMemoryUsage.readBytes(), 1500 << 20);
  });
  test('macOS profiling reads optional graphics and media ledgers', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'memoryLedger');
          return {'process_graphics_bytes': 100, 'process_media_bytes': 12};
        });
    expect(await ProcessMemoryUsage.readLedger(), {
      'process_graphics_bytes': 100,
      'process_media_bytes': 12,
    });
  });
  test('missing native metric safely falls back to RSS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(await ProcessMemoryUsage.readBytes(), greaterThan(0));
  });
  test('invalid native metric safely falls back to RSS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => -1);
    expect(await ProcessMemoryUsage.readBytes(), greaterThan(0));
  });
  test('portable fallback does not invoke the macOS channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => fail('unexpected macOS probe'),
        );
    expect(await ProcessMemoryUsage.readBytes(), greaterThan(0));
    expect(await ProcessMemoryUsage.readLedger(), isEmpty);
    expect(ProcessMemoryUsage.limitFor(TargetPlatform.android), 384 << 20);
    expect(ProcessMemoryUsage.limitFor(TargetPlatform.macOS), 768 << 20);
  });
}
