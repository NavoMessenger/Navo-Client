import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_models.dart';
import 'package:navo/broadcast/broadcast_selection.dart';

BroadcastTarget target(int id, {int topic = 0}) =>
    BroadcastTarget(chatId: id, title: 'Peer $id', topicId: topic);
void main() {
  test('select all and invert only affect the loaded matching scope', () {
    final s = BroadcastSelection([target(9)]);
    addTearDown(s.dispose);
    s.selectAll([target(1), target(2)]);
    expect(s.targets.map((t) => t.chatId), [9, 1, 2]);
    s.invert([target(2), target(3)]);
    expect(s.targets.map((t) => t.chatId), [9, 1, 3]);
    s.clearScope([target(1)]);
    expect(s.targets.map((t) => t.chatId), [9, 3]);
    s.clear();
    expect(s.count, 0);
  });
  test('bulk operations emit once and deduplicate chats', () {
    final s = BroadcastSelection([]);
    addTearDown(s.dispose);
    var notifications = 0;
    s.addListener(() => notifications++);
    s.selectAll([target(1), target(1), target(2)]);
    expect(notifications, 1);
    expect(s.count, 2);
    s.invert([target(1), target(2)]);
    expect(notifications, 2);
    expect(s.count, 0);
  });
  test('newly loaded rows are not automatically selected', () {
    final s = BroadcastSelection([]);
    addTearDown(s.dispose);
    s.selectAll([target(1)]);
    s.metadataBatch([
      {'id': 1},
      {'id': 2},
    ]);
    expect(s.contains(2), false);
    expect(s.count, 1);
  });
  test(
    'forum groups can be selected before their topics but cannot confirm',
    () {
      final s = BroadcastSelection([]);
      addTearDown(s.dispose);
      s.metadata(1, forum: true);
      s.selectAll([target(1)]);
      expect(s.pending.single.chatId, 1);
      expect(s.canConfirm, false);
      s.setTopic(1, 8, 'General');
      expect(s.canConfirm, true);
      expect(s.target(1)!.topicId, 8);
      s.setTopic(1, 9, 'Support');
      expect(s.target(1)!.topicId, 9);
      expect(s.count, 1);
    },
  );
  test('cancelled topic choice preserves selection and pending state', () {
    final s = BroadcastSelection([]);
    addTearDown(s.dispose);
    s.metadata(1, forum: true);
    s.toggle(target(1));
    expect(s.contains(1), true);
    expect(s.needsTopic(1), true);
    expect(s.canConfirm, false);
    s.toggle(target(1));
    expect(s.canConfirm, true);
  });
  test('metadata failure blocks confirmation until verified or removed', () {
    final s = BroadcastSelection([target(1)]);
    addTearDown(s.dispose);
    s.metadata(1, forum: false, failed: true);
    expect(s.canConfirm, false);
    s.metadata(1, forum: false);
    expect(s.canConfirm, true);
  });
  test('selection in another folder retains its topic', () {
    final s = BroadcastSelection([target(9, topic: 88)]);
    addTearDown(s.dispose);
    s.metadata(9, forum: true);
    s.selectAll([target(1)]);
    s.invert([target(1), target(2)]);
    expect(s.target(9)!.topicId, 88);
  });
}
