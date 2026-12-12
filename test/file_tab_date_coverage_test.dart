import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/download_manager_controller.dart';

void main() {
  test('download items retain message or completion dates through copies', () {
    const item = DownloadItem(
      fileId: 1,
      fileName: 'report.pdf',
      downloaded: 10,
      total: 10,
      isActive: false,
      isCompleted: true,
      isPaused: false,
      date: 1_700_000_000,
    );

    expect(item.copyWith(isCompleted: false).date, 1_700_000_000);
  });

  test('shared file and media grids render their message dates', () {
    final source = File('lib/chat/shared_media_view.dart').readAsStringSync();

    expect(source, contains('trailing: _messageDate(m)'));
    expect(source, contains("_overlayPill(dateLabel)"));
  });

  test('global and in-chat search results already render dates', () {
    final global = File('lib/chats/search_view.dart').readAsStringSync();
    final chat = File('lib/chat/chat_search_view.dart').readAsStringSync();

    expect(global, contains('timeLabel: DateText.listLabel(message.date)'));
    expect(chat, contains('DateText.listLabel(m.date)'));
  });
}
