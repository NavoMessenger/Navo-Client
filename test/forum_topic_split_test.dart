//
//  forum_topic_split_test.dart
//
//  Guards splitForumTopics: the admin-only hidden section partition used by
//  the forum topic browser (official TopicsFragment keeps hidden topics under
//  a separate bottom section).
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/channels/forum_topic_controller.dart';

ForumTopicItem _topic(
  int id, {
  bool isGeneral = false,
  bool isHidden = false,
}) => ForumTopicItem(id: id, name: 't$id', isGeneral: isGeneral, isHidden: isHidden);

void main() {
  test('regular and General topics stay in the visible list', () {
    final split = splitForumTopics(
      [_topic(1), _topic(2, isGeneral: true), _topic(3)],
      canManage: true,
    );
    expect(split.visible.map((t) => t.id), [1, 2, 3]);
    expect(split.hidden, isEmpty);
  });

  test('hidden non-General topics move to the hidden group for admins', () {
    final split = splitForumTopics(
      [_topic(1), _topic(2, isHidden: true), _topic(3, isHidden: true)],
      canManage: true,
    );
    expect(split.visible.map((t) => t.id), [1]);
    expect(split.hidden.map((t) => t.id), [2, 3]);
  });

  test('hidden group is filtered out for non-managers', () {
    final split = splitForumTopics(
      [_topic(1), _topic(2, isHidden: true)],
      canManage: false,
    );
    expect(split.visible.map((t) => t.id), [1]);
    expect(split.hidden, isEmpty);
  });

  test('hidden General topic never enters the hidden group', () {
    final split = splitForumTopics(
      [_topic(1, isGeneral: true, isHidden: true), _topic(2)],
      canManage: true,
    );
    expect(split.visible.map((t) => t.id), [1, 2]);
    expect(split.hidden, isEmpty);
  });

  test('empty input yields empty partitions', () {
    final split = splitForumTopics(const [], canManage: true);
    expect(split.visible, isEmpty);
    expect(split.hidden, isEmpty);
  });
}
