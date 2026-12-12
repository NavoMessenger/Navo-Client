import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/media_send_prepare.dart';
import 'package:navo/chat/outgoing_media_queue.dart';
import 'package:navo/chat/outgoing_send_context.dart';

void main() {
  var nextId = 100;
  OutgoingMediaJob job(List<MediaSendItem> items) => OutgoingMediaJob(
    context: const OutgoingSendContext(
      clientId: 7,
      chatId: 99,
      topicKind: OutgoingMessageTopicKind.forum,
      messageThreadId: 42,
      reply: OutgoingReplySnapshot(messageId: 55),
      sendingId: 1,
      scheduleDate: 12345,
      paidMessageStarCount: 2,
    ),
    items: items,
    nextSendingId: () => ++nextId,
    caption: {'@type': 'formattedText', 'text': 'caption'},
  );
  MediaSendItem photo(String path) =>
      MediaSendItem(path: path, kind: ComposerLocalMediaKind.photo);
  Future<Map<String, dynamic>> content(
    String path,
    ComposerLocalMediaKind kind,
    Map<String, dynamic>? caption,
    OutgoingMediaGeometryCache cache,
  ) async => {'kind': kind.name, 'path': path, 'caption': ?caption};

  testWidgets('confirmed send survives destruction of its originating route', (
    tester,
  ) async {
    final prepared = Completer<String>();
    final requests = <Map<String, dynamic>>[];
    final queue = OutgoingMediaQueue(
      isClientAvailable: (id) => id == 7,
      prepare: (_, _, _, _, _) => prepared.future,
      buildContent: content,
      submit: (request, id) {
        expect(id, 7);
        requests.add(request);
      },
    );
    Future<void>? send;
    await tester.pumpWidget(
      MaterialApp(
        home: TextButton(
          onPressed: () {
            send = queue.enqueue(job([photo('original')]));
          },
          child: const Text('send'),
        ),
      ),
    );
    await tester.tap(find.text('send'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    prepared.complete('prepared');
    await tester.runAsync(() => send!);
    expect(requests.single['chat_id'], 99);
    expect(requests.single['topic_id']['forum_topic_id'], 42);
    expect(requests.single['reply_to']['message_id'], 55);
    expect(requests.single['options']['scheduling_state']['send_date'], 12345);
    expect(requests.single['options']['paid_message_star_count'], 2);
  });

  test(
    'snapshots edited paths before waiting in the application queue',
    () async {
      final gate = Completer<String>();
      final paths = <String>[];
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) {
          paths.add(path);
          return paths.length == 1 ? gate.future : Future.value(path);
        },
        buildContent: content,
        submit: (_, _) {},
      );
      final first = queue.enqueue(job([photo('first')]));
      final item = photo('source')..editedPath = 'edit-at-confirmation';
      final second = queue.enqueue(job([item]));
      item.editedPath = 'later-edit';
      gate.complete('first');
      await Future.wait([first, second]);
      expect(paths, ['first', 'edit-at-confirmation']);
    },
  );

  test(
    'prepares and submits albums incrementally, caption only once',
    () async {
      final requests = <Map<String, dynamic>>[];
      var prepared = 0;
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) async {
          prepared++;
          return path;
        },
        buildContent: content,
        submit: (request, _) {
          expect(
            prepared,
            requests.isEmpty
                ? 10
                : requests.length == 1
                ? 20
                : 23,
          );
          requests.add(request);
        },
      );
      final work = job(List.generate(23, (i) => photo('$i')));
      await queue.enqueue(work);
      expect(
        requests.map((r) => (r['input_message_contents'] as List).length),
        [10, 10, 3],
      );
      final all = requests
          .expand((r) => r['input_message_contents'] as List)
          .toList();
      expect(all.where((c) => c['caption'] != null).length, 1);
      expect(work.submittedRequests, 3);
      expect(requests.map((r) => r['options']['sending_id']).toSet().length, 3);
    },
  );

  test('keeps documents separate and animations outside albums', () async {
    final requests = <Map<String, dynamic>>[];
    final queue = OutgoingMediaQueue(
      isClientAvailable: (_) => true,
      prepare: (path, _, _, _, _) async => path,
      buildContent: content,
      submit: (request, _) => requests.add(request),
    );
    await queue.enqueue(
      job([
        photo('photo'),
        MediaSendItem(path: 'doc1', kind: ComposerLocalMediaKind.document),
        MediaSendItem(path: 'gif1', kind: ComposerLocalMediaKind.animation),
        MediaSendItem(path: 'doc2', kind: ComposerLocalMediaKind.document),
        MediaSendItem(path: 'gif2', kind: ComposerLocalMediaKind.animation),
      ]),
    );
    expect(requests.map((r) => r['@type']), [
      'sendMessage',
      'sendMessageAlbum',
      'sendMessage',
      'sendMessage',
    ]);
    expect(requests[1]['input_message_contents'].map((c) => c['kind']), [
      'document',
      'document',
    ]);
  });

  test(
    'account removed during preparation prevents stale submission',
    () async {
      var available = true;
      final started = Completer<void>(), gate = Completer<String>();
      var submissions = 0;
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => available,
        prepare: (_, _, _, _, _) {
          started.complete();
          return gate.future;
        },
        buildContent: content,
        submit: (_, _) => submissions++,
      );
      final sending = queue.enqueue(job([photo('photo')]));
      final expectation = expectLater(sending, throwsStateError);
      await started.future;
      available = false;
      gate.complete('photo');
      await expectation;
      expect(submissions, 0);
    },
  );

  test(
    'failed preparation does not block the next send or overlap heavy work',
    () async {
      var active = 0, peak = 0;
      final submitted = <String>[];
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) async {
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(Duration.zero);
          active--;
          if (path == 'bad') throw StateError('decode failed');
          return path;
        },
        buildContent: content,
        submit: (request, _) =>
            submitted.add(request['input_message_content']['path']),
      );
      final failed = queue.enqueue(job([photo('bad')]));
      final expectation = expectLater(failed, throwsStateError);
      final next = queue.enqueue(job([photo('good')]));
      await expectation;
      await next;
      expect(peak, 1);
      expect(submitted, ['good']);
    },
  );
  test(
    'bounds preparation to two and preserves out-of-order completion ordering',
    () async {
      final gates = List.generate(6, (_) => Completer<void>());
      final started = <int>[];
      final requests = <Map<String, dynamic>>[];
      var active = 0, peak = 0;
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) async {
          final index = int.parse(path);
          started.add(index);
          active++;
          if (active > peak) peak = active;
          await gates[index].future;
          active--;
          return path;
        },
        buildContent: content,
        submit: (request, _) => requests.add(request),
      );
      final sending = queue.enqueue(job(List.generate(6, (i) => photo('$i'))));
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1]);
      for (var i = 0; i < 6; i += 2) {
        gates[i + 1].complete();
        await Future<void>.delayed(Duration.zero);
        expect(requests, isEmpty);
        gates[i].complete();
        await Future<void>.delayed(Duration.zero);
      }
      await sending;
      expect(peak, 2);
      final contents = requests.single['input_message_contents'] as List;
      expect(contents.map((item) => item['path']), [
        '0',
        '1',
        '2',
        '3',
        '4',
        '5',
      ]);
      expect(contents.where((item) => item['caption'] != null), hasLength(1));
    },
  );

  test(
    'failed parallel pair drains before the next job and submits no partial album',
    () async {
      final fail = Completer<void>(), other = Completer<void>();
      final started = <String>[];
      final requests = <Map<String, dynamic>>[];
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) async {
          started.add(path);
          if (path == 'fail') {
            await fail.future;
            throw StateError('failed preparation');
          }
          if (path == 'other') await other.future;
          return path;
        },
        buildContent: content,
        submit: (request, _) => requests.add(request),
      );
      final first = queue.enqueue(
        job([photo('fail'), photo('other'), photo('never')]),
      );
      final checked = expectLater(first, throwsStateError);
      final second = queue.enqueue(job([photo('next')]));
      await Future<void>.delayed(Duration.zero);
      fail.complete();
      await Future<void>.delayed(Duration.zero);
      expect(started, ['fail', 'other']);
      expect(requests, isEmpty);
      other.complete();
      await checked;
      await second;
      expect(started, ['fail', 'other', 'next']);
      expect(requests.single['input_message_content']['path'], 'next');
    },
  );
}
