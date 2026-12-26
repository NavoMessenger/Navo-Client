import 'package:flutter_test/flutter_test.dart';
import 'package:navo/channels/forum_topic_controller.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  testWidgets('a single topic does not poison the forum page cache', (
    tester,
  ) async {
    final offsets = <int>[];
    final controller = ForumTopicController.forTesting(
      TdClient.forTesting(
        clients: {0: 123},
        query: (request, _) async {
          if (request['@type'] == 'getMe') return {'id': 1};
          if (request['@type'] == 'getForumTopic')
            return {
              'info': {'forum_topic_id': 7},
            };
          if (request['@type'] == 'createForumTopic')
            return {'@type': 'forumTopicInfo', 'forum_topic_id': 99};
          final offset = request['offset_forum_topic_id'] as int;
          offsets.add(offset);
          return {
            'topics': [
              if (offset != 10)
                {
                  'info': {'forum_topic_id': offset == 0 ? 7 : 42},
                },
            ],
            'next_offset_forum_topic_id': offset == 0 ? 10 : 20,
          };
        },
      ),
    );
    addTearDown(controller.reset);
    await controller.ensureTopic(-1, 7);
    expect(controller.hasPage(-1), isFalse);
    await controller.load(-1);
    await controller.loadMore(-1);
    expect(controller.canLoadMore(-1), isTrue);
    await controller.loadMore(-1);
    expect(controller.canLoadMore(-1), isFalse);
    expect(offsets, [0, 10, 20]);
    expect(controller.topicsOf(-1).map((t) => t.id), unorderedEquals([7, 42]));
    int? created;
    await controller.createTopic(
      -1,
      'new',
      iconColor: 1,
      iconCustomEmojiId: 0,
      onCreated: (id) => created = id,
    );
    expect(created, 99);
  });
}
