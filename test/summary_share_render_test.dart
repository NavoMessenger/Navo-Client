import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/summary/summary_result.dart';
import 'package:navo/summary/summary_share_render.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('buildSummarySharePng returns non-empty PNG bytes', () async {
    final bytes = await buildSummarySharePng(
      result: const SummaryResult(
        title: 'Daily wrap',
        bullets: ['First point', 'Second point with more text'],
        todo: 'Follow up tomorrow',
        raw: '',
      ),
      chatTitle: 'Test Group',
      rangeLabel: '24h',
      brandColor: const Color(0xFF3B82F6),
      todoLabel: 'Todo',
      brightness: Brightness.light,
      footer: '—— Summarized with Navo · @navoapp',
    );

    expect(bytes, isNotNull);
    expect(bytes!.length, greaterThan(100));
    // PNG magic
    expect(bytes[0], 0x89);
    expect(bytes[1], 0x50);
    expect(bytes[2], 0x4E);
    expect(bytes[3], 0x47);
  });
}
