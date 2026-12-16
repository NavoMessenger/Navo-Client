import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_picker_search.dart';
import 'package:navo/tdlib/chat_search_cursor.dart';
import 'package:navo/tdlib/forum_topic_pages.dart';
import 'package:navo/tdlib/message_search_pages.dart';

void main() {
  test(
    'a failed archive retries without restarting a completed main list',
    () async {
      var main = 0, archive = 0;
      Future<Map<String, dynamic>> query(Map<String, dynamic> r) async {
        final archived = r['chat_list']['@type'] == 'chatListArchive';
        if (archived) {
          if (++archive == 1) throw StateError('offline');
        } else {
          main++;
        }
        return {
          'messages': [
            {'chat_id': archived ? 2 : 1, 'id': 42},
          ],
        };
      }

      final first = await searchMessageLists(
        query: query,
        term: 'abc',
        filter: 'searchMessagesFilterAudio',
        limit: 50,
        offset: '',
      );
      expect(first.failed, isTrue);
      expect(first.messages.single['chat_id'], 1);
      final second = await searchMessageLists(
        query: query,
        term: 'abc',
        filter: 'searchMessagesFilterAudio',
        limit: 50,
        offset: first.nextOffset,
      );
      expect(second.failed, isFalse);
      expect(second.messages.single['chat_id'], 2);
      expect(second.nextOffset, isEmpty);
      expect(main, 1);
      expect(archive, 2);
    },
  );
  test('no-progress contact chat pages pause for explicit retry', () async {
    await expectLater(
      pickerChatPage(
        (request) async => {
          'chat_ids': [1, 2],
        },
        'chatListMain',
        102,
        previousCount: 2,
      ),
      throwsStateError,
    );
  });

  test(
    'archive can continue alone, equal message IDs in different chats survive',
    () async {
      final calls = <String>[];
      Future<Map<String, dynamic>> query(Map<String, dynamic> r) async {
        final list = r['chat_list']['@type'] as String;
        calls.add(list);
        final archive = list == 'chatListArchive';
        final first = r['offset'] == '';
        return {
          'messages': [
            {'chat_id': archive ? 2 : 1, 'id': first ? 42 : 41},
          ],
          if (archive) 'next_offset': 'a|b',
        };
      }

      final page = await searchMessageLists(
        query: query,
        term: 'term',
        filter: 'searchMessagesFilterEmpty',
        limit: 50,
        offset: '',
      );
      expect(page.messages.length, 2);
      final more = await searchMessageLists(
        query: query,
        term: 'term',
        filter: 'searchMessagesFilterEmpty',
        limit: 50,
        offset: page.nextOffset,
      );
      expect(more.messages.single['id'], 41);
      expect(more.nextOffset, isEmpty);
      expect(calls, ['chatListMain', 'chatListArchive', 'chatListArchive']);
    },
  );

  test(
    'chat search follows a short or filtered page and stops on zero or a repeated cursor',
    () {
      expect(
        chatSearchCursor(
          {'messages': [], 'next_from_message_id': '91'},
          100,
          50,
        ),
        91,
      );
      expect(
        chatSearchCursor(
          {
            'messages': [
              {'id': 91},
            ],
            'next_from_message_id': 0,
          },
          100,
          1,
        ),
        0,
      );
      expect(chatSearchCursor({'next_from_message_id': 100}, 100, 50), 0);
      expect(chatSearchCursor({'next_from_message_id': 101}, 100, 50), 0);
      expect(
        chatSearchCursor(
          {
            'messages': [
              {'id': 91},
            ],
          },
          100,
          1,
        ),
        91,
      );
    },
  );
  test(
    'topic menus follow composite cursor across empty pages and discard duplicates',
    () async {
      var calls = 0;
      final topics = await readForumTopics(123, (r) async {
        expect(r['offset_date'], calls);
        expect(r['offset_message_id'], calls * 10);
        expect(r['offset_forum_topic_id'], calls * 2);
        calls++;
        final next = calls.clamp(0, 2);
        return {
          'topics': [
            if (calls != 2)
              {
                'info': {'forum_topic_id': 1},
              },
            if (calls == 3)
              {
                'info': {'forum_topic_id': 2},
              },
          ],
          'next_offset_date': next,
          'next_offset_message_id': next * 10,
          'next_offset_forum_topic_id': next * 2,
        };
      }, () => true);
      expect(calls, 3);
      expect(topics.length, 2);
    },
  );
  test('topic hydration stops when its owning session expires', () async {
    var active = true;
    final topics = await readForumTopics(1, (r) async {
      active = false;
      return {
        'topics': [
          {'forum_topic_id': 1},
        ],
      };
    }, () => active);
    expect(topics, isEmpty);
  });
  test(
    'settings search merges existing server chats without adding public or contact suggestions',
    () async {
      final calls = <String>[];
      final results = <int>[];
      await searchPickerTargets(
        '@someone',
        existingChatsOnly: true,
        query: (request) async {
          calls.add(request['@type'] as String);
          expect(request['query'], 'someone');
          return {
            'chat_ids': [1, if (request['@type'] == 'searchChatsOnServer') 2],
          };
        },
        current: () => true,
        append: (ids, contacts) async {
          expect(contacts, isFalse);
          results.addAll(ids);
        },
      );
      expect(calls, unorderedEquals(['searchChats', 'searchChatsOnServer']));
      expect(results, unorderedEquals([1, 2]));
    },
  );
}
