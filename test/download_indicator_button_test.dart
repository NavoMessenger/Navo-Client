import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/download_indicator_button.dart';

void main() {
  test('active downloads keep active and paused work in the badge', () {
    final state = resolveDownloadIndicatorState(
      activeCount: 2,
      pausedCount: 3,
      recentCount: 8,
      overallFraction: 0.4,
    );

    expect(state.mode, DownloadIndicatorMode.active);
    expect(state.badgeCount, 5);
    expect(state.progress, 0.4);
  });

  test('paused-only downloads retain the known aggregate progress', () {
    final state = resolveDownloadIndicatorState(
      activeCount: 0,
      pausedCount: 3,
      recentCount: 8,
      overallFraction: 0.65,
    );

    expect(state.mode, DownloadIndicatorMode.paused);
    expect(state.badgeCount, 3);
    expect(state.progress, 0.65);
  });

  test('recent-only downloads render as completed', () {
    final state = resolveDownloadIndicatorState(
      activeCount: 0,
      pausedCount: 0,
      recentCount: 4,
      overallFraction: null,
    );

    expect(state.mode, DownloadIndicatorMode.recent);
    expect(state.badgeCount, 4);
    expect(state.progress, 1);
  });

  test('compact sidebars use the same 40px action extent', () {
    expect(downloadIndicatorHitExtent(compact: true), 40);
    expect(downloadIndicatorHitExtent(compact: false), 44);
  });

  test('chat-list header never width-gates the download indicator', () {
    final source = File('lib/chats/chat_list_view.dart').readAsStringSync();
    final start = source.indexOf('Widget _header()');
    final end = source.indexOf('// MARK: - List', start);
    final header = source.substring(start, end);

    expect(header, contains('DownloadIndicatorButton('));
    expect(header, contains('compact: compactActions'));
    expect(
      header,
      isNot(
        contains(
          'if (!compactActions)\n                      DownloadIndicatorButton',
        ),
      ),
    );
  });
}
