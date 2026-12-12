import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_snapshot_merge.dart';

void main() {
  test('same message cannot regress from sent to pending', () {
    expect(mergeLastMessageState({'id': 1, 'sending_state': null},
      {'id': 1, 'sending_state': {'@type': 'messageSendingStatePending'}})?['sending_state'], isNull);
    expect(mergeLastMessageState({'id': 2}, {'id': 1})?['id'], 1);
  });
  test('late snapshot retains live read and last-message fields', () {
    final before = {'unread_count': 22, 'last_message': {'id': 100}};
    final current = {'unread_count': 0, 'last_message': {'id': 200}};
    final merged = mergeChatSnapshot({...before, 'title': 'resolved'}, before, current);
    expect(merged['unread_count'], 0);
    expect(merged['last_message'], {'id': 200});
    expect(merged['title'], 'resolved');
  });
  test('explicit field revisions protect ABA and deletion tombstones', () {
    final merged = mergeChatSnapshot(
      {'unread_count': 5, 'last_message': {'id': 100}},
      {'unread_count': 0, 'last_message': null},
      {'unread_count': 0, 'last_message': null},
      changedFields: {'unread_count', 'last_message'},
    );
    expect(merged['unread_count'], 0);
    expect(merged['last_message'], isNull);
  });
  test('untouched fields accept authoritative response', () {
    expect(mergeChatSnapshot({'unread_count': 2}, {'unread_count': 0},
      {'unread_count': 0}, changedFields: {})['unread_count'], 2);
  });
}
