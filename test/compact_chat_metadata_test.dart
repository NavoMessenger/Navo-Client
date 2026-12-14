import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_update_batch.dart';

Map<String, dynamic> _decode(String raw) =>
    (TdUpdateBatchBuilder()..addRaw(raw)).take().single as Map<String, dynamic>;

void main() {
  test(
    'chat metadata crosses a ReceivePort and retains JSON and mutation semantics',
    () async {
      const raw =
          '{"@type":"updateNewChat","chat":{"@type":"chat","id":7,'
          '"type":{"@type":"chatTypeSupergroup","supergroup_id":8,"is_channel":false},'
          '"positions":[{"@type":"chatPosition","list":{"@type":"chatListFolder","chat_folder_id":3},'
          '"order":"9223372036854775807","is_pinned":true}]}}';
      final receive = ReceivePort();
      addTearDown(receive.close);
      final send = receive.sendPort;
      await Isolate.run(() => send.send(_decode(raw)));
      final update = await receive.first as Map<String, dynamic>;
      expect(jsonEncode(update), raw);
      final chat = update['chat'] as Map<String, dynamic>;
      final type = chat['type'] as Map<String, dynamic>;
      final copy = Map<String, dynamic>.of(type);
      expect(type['absent'], isNull);
      expect(type.remove('missing'), isNull);
      final keys = type.keys;
      type['supergroup_id'] = 77;
      type['is_channel'] = null;
      expect(type.containsKey('is_channel'), isTrue);
      expect(type.remove('is_channel'), isNull);
      type['added'] = true;
      expect(keys.toList(), ['@type', 'supergroup_id', 'added']);
      expect(type['supergroup_id'], 77);
      expect(copy['supergroup_id'], 8);
      expect(copy['is_channel'], false);
      final position = chat['positions'].single as Map<String, dynamic>;
      final list = position['list'] as Map<String, dynamic>;
      list.clear();
      expect(list, isEmpty);
      list.addAll({'@type': 'chatListArchive'});
      expect(list.keys.single, '@type');
      expect(jsonEncode(_decode(raw)), raw);
    },
  );

  test('unknown fields, key order, missing data and type alternatives survive', () {
    for (final raw in [
      '{"@type":"chat","type":{"@type":"chatTypePrivate","user_id":4}}',
      '{"@type":"chat","type":{"user_id":4,"@type":"chatTypePrivate"}}',
      '{"@type":"chat","type":{"@type":"chatTypePrivate","future":true}}',
      '{"@type":"chat","type":{"@type":"chatTypePrivate","user_id":4,"future":null}}',
      '{"@type":"updateChat","chat":{"type":{"@type":"chatTypeSecret","secret_chat_id":5,"user_id":6}}}',
      '{"@type":"updateChatLastMessage","positions":[null,{"list":{"@type":"chatListMain"}}]}',
      '{"@type":"updateChatDraftMessage","positions":[]}',
      '{"@type":"updateChatPosition","position":{"@type":"chatPosition","list":{"@type":"chatListArchive"},"order":"0","is_pinned":false}}',
      '{"@type":"updateChatPosition"}',
      '{"@type":"chat","type":null,"positions":"unknown"}',
    ]) {
      expect(jsonEncode(_decode(raw)), raw);
    }
  });

  test('writes do not leak across records with identical schemas', () {
    const raw =
        '{"@type":"chat","type":{"@type":"chatTypeBasicGroup","basic_group_id":9}}';
    final first = _decode(raw)['type'] as Map<String, dynamic>;
    final second = _decode(raw)['type'] as Map<String, dynamic>;
    first['basic_group_id'] = 19;
    expect(second['basic_group_id'], 9);
    final iterator = first.keys.iterator;
    expect(iterator.moveNext(), isTrue);
    first['new'] = null;
    expect(iterator.moveNext, throwsConcurrentModificationError);
    expect(second, isNot(contains('new')));
    second.clear();
    expect(second, isEmpty);
    expect(first['basic_group_id'], 19);
  });
}
