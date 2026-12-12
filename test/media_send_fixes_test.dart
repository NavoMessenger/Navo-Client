import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:image/image.dart' as img;
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/local_video_metadata.dart';
import 'package:navo/chat/media_send_prepare.dart';
import 'package:navo/chat/media_work_pool.dart';
import 'package:navo/chat/message_action_menu.dart';
import 'package:navo/chat/outgoing_media_files.dart';
import 'package:navo/chat/outgoing_media_queue.dart';
import 'package:navo/chat/outgoing_send_context.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const clipboard = MethodChannel('navo/clipboard');
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('navo-flow-fixes-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (call) async => directory.path);
  });
  tearDownAll(() async {
    await OutgoingMediaFiles.flush();
    if (await directory.exists()) await directory.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(clipboard, null);
  });
  var id = 500;
  test(
    'clipboard source failures are reported without falling back to another representation',
    () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(clipboard, (call) async {
            calls.add(call.method);
            if (call.method == 'readFiles') {
              throw PlatformException(code: 'clipboard_read_failed');
            }
            return null;
          });
      await expectLater(
        readClipboardPasteContent(),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, ['readFiles']);
    },
  );
  test(
    'owned inputs are journaled before submission and released after cancellation',
    () async {
      final source = await File(
        '${directory.path}/original-document.json',
      ).writeAsString('{"kept":true}');
      final copied = await OutgoingMediaFiles.copy(source.path);
      await OutgoingMediaFiles.flush(requireDurable: true);
      final manifest = File(
        '${(await OutgoingMediaFiles.root()).path}/ownership.json',
      );
      expect(
        (jsonDecode(await manifest.readAsString()) as Map)['staged'],
        contains(copied),
      );
      await OutgoingMediaFiles.handOff([copied]);
      final submitted = jsonDecode(await manifest.readAsString()) as Map;
      expect(submitted['submitted'], contains(copied));
      expect(submitted['staged'], isNot(contains(copied)));
      await OutgoingMediaFiles.release(copied);
      await OutgoingMediaFiles.flush();
      expect(await File(copied).exists(), isFalse);
      expect(await source.readAsString(), '{"kept":true}');
    },
  );
  test(
    'queued offscreen video probes are skipped without blocking a sender',
    () async {
      final gates = [Completer<void>(), Completer<void>()];
      final entered = [Completer<void>(), Completer<void>()];
      final holds = List.generate(
        2,
        (i) => MediaWorkPool.shared.run(() async {
          entered[i].complete();
          await gates[i].future;
        }),
      );
      await Future.wait(entered.map((e) => e.future));
      var calls = 0, visible = true;
      final cache = LocalVideoMetadata(
        probe: (path, {includePreview = false}) async {
          calls++;
          return const fvp.FvpMediaProbeResult(
            width: 160,
            height: 90,
            durationMilliseconds: 1000,
          );
        },
      );
      final file = await File(
        '${directory.path}/cancelled-probe.mp4',
      ).writeAsBytes([1]);
      final hidden = cache.load(
        file.path,
        thumbnail: true,
        isCurrent: () => visible,
      );
      // Let the filesystem identity check enqueue the probe behind both gates.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final sender = cache.load(file.path);
      visible = false;
      for (final gate in gates) {
        gate.complete();
      }
      await Future.wait(holds);
      expect(await hidden, isNull);
      expect((await sender)?.metadata.width, 160);
      expect(calls, 1);
    },
  );

  test(
    'failed-message retry retains TDLib delay, price and reply requirements',
    () {
      final before = DateTime.now();
      final message = TDParse.message({
        'id': 42,
        'chat_id': 1,
        'is_outgoing': true,
        'content': {
          '@type': 'messageText',
          'text': {'text': 'retry'},
        },
        'sending_state': {
          '@type': 'messageSendingStateFailed',
          'can_retry': true,
          'retry_after': 1.5,
          'required_paid_message_star_count': 5,
          'need_drop_reply': true,
          'error': {'message': 'RETRY_LATER'},
        },
      })!;
      expect(message.canRetrySend, isTrue);
      expect(message.sendRetryAfter, 1.5);
      expect(
        message.sendRetryAt!.difference(before).inMilliseconds,
        inInclusiveRange(1500, 2000),
      );
      expect(message.sendRequiredStars, 5);
      expect(message.sendNeedsDropReply, isTrue);
      expect(message.sendErrorMessage, 'RETRY_LATER');
      expect(
        MessageActionMenu(
          message: message,
          isPinned: false,
          onSelect: (_) {},
        ).layout(false).actions,
        contains(MessageAction.retrySend),
      );
      final permanent = ChatMessage(
        id: 43,
        isOutgoing: true,
        text: '',
        date: 1,
        contentType: 'messageText',
        isFailed: true,
      );
      expect(
        MessageActionMenu(
          message: permanent,
          isPinned: false,
          onSelect: (_) {},
        ).layout(false).actions,
        isNot(contains(MessageAction.retrySend)),
      );
    },
  );
  OutgoingMediaJob job(
    String path, {
    int chat = 1,
    ComposerLocalMediaKind kind = ComposerLocalMediaKind.photo,
    void Function()? validate,
    void Function()? onSubmitted,
  }) => OutgoingMediaJob(
    context: OutgoingSendContext(
      clientId: 7,
      chatId: chat,
      topicKind: OutgoingMessageTopicKind.none,
      sendingId: ++id,
    ),
    items: [MediaSendItem(path: path, kind: kind)],
    nextSendingId: () => ++id,
    validate: validate,
    onSubmitted: onSubmitted,
  );
  Future<Map<String, dynamic>> build(
    String path,
    ComposerLocalMediaKind kind,
    Map<String, dynamic>? caption,
    OutgoingMediaGeometryCache cache,
  ) async => {'path': path, 'caption': caption};

  test(
    'clipboard normalization copies a generic image without renaming or overwriting originals',
    () async {
      final original = File('${directory.path}/photo.bin');
      final existing = File('${directory.path}/photo.png');
      final bytes = Uint8List.fromList([
        0x89,
        0x50,
        0x4e,
        0x47,
        0x0d,
        0x0a,
        0x1a,
        0x0a,
        ...List.filled(64, 0),
      ]);
      await original.writeAsBytes(bytes);
      await existing.writeAsString('unrelated');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            clipboard,
            (call) async => call.method == 'readFiles' ? [original.path] : null,
          );
      final content = await readClipboardPasteContent();
      expect(content.entries, hasLength(1));
      final copied = content.entries.single.path;
      expect(copied, isNot(original.path));
      expect(copied, isNot(existing.path));
      expect(copied.endsWith('.png'), isTrue);
      expect(await original.readAsBytes(), bytes);
      expect(await existing.readAsString(), 'unrelated');
      expect(OutgoingMediaFiles.owns(copied), isTrue);
      await OutgoingMediaFiles.release(copied);
      expect(await original.exists(), isTrue);
      expect(await existing.exists(), isTrue);
    },
  );

  test(
    'a document in another chat does not wait for slow photo preparation',
    () async {
      final gate = Completer<String>(), entered = Completer<void>();
      final sent = <int>[];
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) {
          if (path == 'slow') {
            entered.complete();
            return gate.future;
          }
          return Future.value(path);
        },
        buildContent: build,
        submit: (request, _) => sent.add(request['chat_id'] as int),
      );
      final first = queue.enqueue(job('slow'));
      await entered.future;
      await queue.enqueue(
        job('doc', chat: 2, kind: ComposerLocalMediaKind.document),
      );
      expect(sent, [2]);
      gate.complete('slow');
      await first;
      expect(sent, [2, 1]);
    },
  );

  test(
    'cancelling in-flight preparation never submits the completed result',
    () async {
      final gate = Completer<String>(), entered = Completer<void>();
      var submitted = 0;
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (_, _, _, _, _) {
          entered.complete();
          return gate.future;
        },
        buildContent: build,
        submit: (_, _) => submitted++,
      );
      final task = job('input');
      final sending = queue.enqueue(task);
      await entered.future;
      queue.cancel(task);
      gate.complete('output');
      await sending;
      expect(submitted, 0);
      expect(task.state, LocalMediaSendState.cancelled);
      expect(queue.jobsFor(7, 1, null), isEmpty);
    },
  );

  test(
    'failed preparation remains visible and an explicit retry submits exactly once',
    () async {
      var available = false, submitted = 0, callbacks = 0;
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) async {
          if (!available) throw const MediaCompressionException();
          return path;
        },
        buildContent: build,
        submit: (_, _) => submitted++,
      );
      final task = job('input', onSubmitted: () => callbacks++);
      await expectLater(
        queue.enqueue(task),
        throwsA(isA<MediaCompressionException>()),
      );
      expect(queue.jobsFor(7, 1, null), [task]);
      expect(task.state, LocalMediaSendState.failed);
      available = true;
      await queue.retry(task, original: true);
      expect(task.quality, MediaSendQuality.original);
      expect(submitted, 1);
      expect(callbacks, 1);
    },
  );

  test(
    'permission changes fail the complete selection instead of silently dropping members',
    () async {
      var permitted = false, submitted = 0;
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) async => path,
        buildContent: build,
        submit: (_, _) => submitted++,
      );
      final task = job(
        'input',
        validate: () {
          if (!permitted) throw const MediaSendPermissionException();
        },
      );
      await expectLater(
        queue.enqueue(task),
        throwsA(isA<MediaSendPermissionException>()),
      );
      expect(submitted, 0);
      permitted = true;
      await queue.retry(task);
      expect(submitted, 1);
    },
  );

  test(
    'video probe shares exact-file results and invalidates them after replacement',
    () async {
      var probes = 0;
      final cache = LocalVideoMetadata(
        probe: (path, {includePreview = false}) async {
          probes++;
          return const fvp.FvpMediaProbeResult(
            width: 1920,
            height: 1080,
            durationMilliseconds: 3000,
          );
        },
      );
      final file = await File(
        '${directory.path}/video.mp4',
      ).writeAsBytes([1, 2, 3]);
      await Future.wait([
        cache.load(file.path, thumbnail: true),
        cache.load(file.path, thumbnail: true),
      ]);
      await cache.load(file.path);
      expect(probes, 1);
      await file.writeAsBytes([1, 2, 3, 4]);
      await cache.load(file.path);
      expect(probes, 2);
    },
  );
  test(
    'retrying a later failed album never duplicates the earlier committed album',
    () async {
      var fail = true;
      final sent = <Map<String, dynamic>>[];
      final queue = OutgoingMediaQueue(
        isClientAvailable: (_) => true,
        prepare: (path, _, _, _, _) async {
          if (path == '10' && fail) throw const MediaCompressionException();
          return path;
        },
        buildContent: build,
        submit: (request, _) => sent.add(request),
      );
      final task = OutgoingMediaJob(
        context: const OutgoingSendContext(
          clientId: 7,
          chatId: 1,
          topicKind: OutgoingMessageTopicKind.none,
          sendingId: 1,
        ),
        items: List.generate(
          11,
          (i) => MediaSendItem(path: '$i', kind: ComposerLocalMediaKind.photo),
        ),
        caption: {'@type': 'formattedText', 'text': 'kept caption'},
        nextSendingId: () => ++id,
      );
      await expectLater(
        queue.enqueue(task),
        throwsA(isA<MediaCompressionException>()),
      );
      expect(sent, hasLength(1));
      expect(task.submittedRequests, 1);
      fail = false;
      await queue.retry(task);
      expect(sent, hasLength(2));
      expect(sent[0]['input_message_contents'], hasLength(10));
      expect(sent[1]['input_message_content']['path'], '10');
      expect(sent[1]['input_message_content']['caption'], isNull);
    },
  );

  test(
    'oversized lossless video posters are displayed but not cached',
    () async {
      var calls = 0;
      final cache = LocalVideoMetadata(
        losslessPoster: true,
        maximumPosterBytes: 1,
        probe: (path, {includePreview = false}) async {
          calls++;
          return fvp.FvpMediaProbeResult(
            width: 1,
            height: 1,
            durationMilliseconds: 1000,
            previewWidth: 1,
            previewHeight: 1,
            previewRgba: Uint8List.fromList([0, 0, 255, 255]),
          );
        },
      );
      final file = await File(
        '${directory.path}/lossless.mp4',
      ).writeAsBytes([0]);

      final first = await cache.load(file.path, thumbnail: true);
      final image = img.decodePng(first!.thumbnail!)!;
      expect(image.getPixel(0, 0).r, 255);
      expect(await cache.load(file.path, thumbnail: true), isNot(same(first)));
      expect(calls, 2);
    },
  );

  test(
    'cached video posters preserve BGRA colors, pixel aspect and rotation',
    () async {
      final cache = LocalVideoMetadata(
        probe: (path, {includePreview = false}) async =>
            fvp.FvpMediaProbeResult(
              width: 3,
              height: 2,
              durationMilliseconds: 1000,
              rotationDegrees: 90,
              pixelAspectRatio: 2,
              previewWidth: 3,
              previewHeight: 2,
              previewRgba: Uint8List.fromList(
                List.generate(
                  6,
                  (_) => [0, 0, 255, 255],
                ).expand((pixel) => pixel).toList(),
              ),
            ),
      );
      final file = await File('${directory.path}/poster.mp4').writeAsBytes([0]);
      final info = await cache.load(file.path, thumbnail: true);
      final poster = img.decodeJpg(info!.thumbnail!)!;
      expect(poster.width, 2);
      expect(poster.height, 6);
      expect(poster.getPixel(0, 0).r, greaterThan(200));
      expect(poster.getPixel(0, 0).b, lessThan(30));
    },
  );
}
