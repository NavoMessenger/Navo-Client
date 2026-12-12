import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// macOS RSS excludes much of the app's compressed and GPU-backed memory.
/// Use the OS footprint there, with RSS as the portable, bounded fallback.
abstract final class ProcessMemoryUsage {
  static const _channel = MethodChannel('navo/process_memory');

  static Future<int> readBytes() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
      try {
        final value = await _channel
            .invokeMethod<int>('physicalFootprint')
            .timeout(const Duration(milliseconds: 300));
        if (value != null && value > 0) return value;
      } catch (_) {
        // Older/secondary engines need not implement the native probe.
      }
    }
    return kIsWeb ? 0 : ProcessInfo.currentRss;
  }

  /// Optional kernel ledger counters for opt-in macOS profiling.
  static Future<Map<String, int>> readLedger() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) {
      return const {};
    }
    try {
      return await _channel
              .invokeMapMethod<String, int>('memoryLedger')
              .timeout(const Duration(milliseconds: 300)) ??
          const {};
    } catch (_) {
      return const {};
    }
  }

  static int limitFor(TargetPlatform platform) => switch (platform) {
    TargetPlatform.android || TargetPlatform.iOS => 384 << 20,
    _ => 768 << 20,
  };
}
