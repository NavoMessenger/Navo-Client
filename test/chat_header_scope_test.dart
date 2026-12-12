import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';

void main() {
  test('stale scope never starts header request', () async {
    var calls = 0;
    await expectLater(queryChatHeaderInScope(isCurrent: () => false,
      query: () async { calls++; return {}; }), throwsStateError);
    expect(calls, 0);
  });
  test('account/topic switch rejects late header before caller can commit', () async {
    final response = Completer<Map<String, dynamic>>();
    var generation = 1;
    var commits = 0;
    final result = queryChatHeaderInScope(isCurrent: () => generation == 1,
      query: () => response.future).then((value) { commits++; return value; });
    final expectation = expectLater(result, throwsStateError);
    generation = 3; // A -> B -> A is still a different scope.
    response.complete({'is_forum': true});
    await expectation;
    expect(commits, 0);
  });
  test('current header returns unchanged data', () async {
    final data = <String, dynamic>{'is_forum': true};
    expect(await queryChatHeaderInScope(isCurrent: () => true,
      query: () async => data), same(data));
  });
}
