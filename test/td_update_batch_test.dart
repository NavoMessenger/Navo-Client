import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_update_batch.dart';

void main() {
  test('coalesces only repeated updateFile entries', () {
    final batch = TdUpdateBatchBuilder()
      ..addRaw(jsonEncode({'@type': 'updateNewMessage', 'seq': 1}))
      ..addRaw(
        jsonEncode({
          '@type': 'updateFile',
          'file': {'id': 7, 'size': 1},
        }),
      )
      ..addRaw(jsonEncode({'@type': 'ok', '@extra': 'request-1'}))
      ..addRaw(
        jsonEncode({
          '@type': 'updateFile',
          'file': {'id': 7, 'size': 2},
        }),
      )
      ..addRaw(jsonEncode({'@type': 'updateChatPosition', 'seq': 2}));

    final items = batch.take().cast<Map<String, dynamic>>();
    expect(items.map((item) => item['@type']), <String>[
      'updateNewMessage',
      'ok',
      'updateFile',
      'updateChatPosition',
    ]);
    expect((items[2]['file'] as Map<String, dynamic>)['size'], 2);
  });

  test('preserves malformed input for the existing safety path', () {
    final batch = TdUpdateBatchBuilder()..addRaw('{broken');
    expect(batch.take(), <Object>['{broken']);
  });

  test('does not merge equal file ids from different accounts', () {
    final batch = TdUpdateBatchBuilder()
      ..addRaw(
        jsonEncode({
          '@type': 'updateFile',
          '@client_id': 10,
          'file': {'id': 7, 'size': 1},
        }),
      )
      ..addRaw(
        jsonEncode({
          '@type': 'updateFile',
          '@client_id': 20,
          'file': {'id': 7, 'size': 2},
        }),
      );

    final items = batch.take().cast<Map<String, dynamic>>();
    expect(items, hasLength(2));
    expect(items.map((item) => item['@client_id']), <int>[10, 20]);
  });

  test('preserves active to terminal file transition', () {
    final batch = TdUpdateBatchBuilder()
      ..addRaw(
        jsonEncode({
          '@type': 'updateFile',
          '@client_id': 10,
          'file': {
            'id': 7,
            'local': {
              'is_downloading_active': true,
              'is_downloading_completed': false,
            },
          },
        }),
      )
      ..addRaw(
        jsonEncode({
          '@type': 'updateFile',
          '@client_id': 10,
          'file': {
            'id': 7,
            'local': {
              'is_downloading_active': false,
              'is_downloading_completed': false,
            },
          },
        }),
      );

    final items = batch.take().cast<Map<String, dynamic>>();
    expect(items, hasLength(2));
    final states = items.map(
      (item) =>
          ((item['file'] as Map)['local'] as Map)['is_downloading_active'],
    );
    expect(states, <bool>[true, false]);
  });

  test('enforces count and estimated byte limits', () {
    final countBatch = TdUpdateBatchBuilder();
    for (var i = 0; i < TdUpdateBatchBuilder.maxRawEvents; i++) {
      countBatch.addRaw('{}');
    }
    expect(countBatch.isFull(Duration.zero), isTrue);

    final byteBatch = TdUpdateBatchBuilder()
      ..addRaw(
        List<String>.filled(
          TdUpdateBatchBuilder.maxEstimatedBytes ~/ 2,
          'x',
        ).join(),
      );
    expect(byteBatch.isFull(Duration.zero), isTrue);
  });
}
