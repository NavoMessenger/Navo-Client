import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/available_reactions.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test('a known empty reaction update does not trigger a query', () async {
    var calls = 0;
    final td = TdClient.forTesting(
      clients: {0: 10},
      query: (_, _) async {
        calls++;
        return {};
      },
    );
    td.applyUpdateForTesting({
      '@client_id': 10,
      '@type': 'updateActiveEmojiReactions',
      'emojis': <String>[],
    });
    expect(await loadActiveEmojiReactions(tdClient: td), isEmpty);
    expect(calls, 0);
  });
  test(
    'missing reaction bootstrap is single flight and remembered even when empty',
    () async {
      var calls = 0;
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (request, _) async {
          calls++;
          expect(request['@type'], 'getCurrentState');
          return {
            'updates': [
              {'@type': 'updateActiveEmojiReactions', 'emojis': <String>[]},
            ],
          };
        },
      );
      await Future.wait([
        loadActiveEmojiReactions(tdClient: td),
        loadActiveEmojiReactions(tdClient: td),
      ]);
      await loadActiveEmojiReactions(tdClient: td);
      expect(calls, 1);
    },
  );
}
