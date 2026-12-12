import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/composer_local_media.dart';

class RecordingComposer extends ChatViewModel {
  RecordingComposer() : super(chatId: 1, title: 'chat', markReadOnOpen: false);
  final sent = <MediaSendResult>[];
  @override
  Future<void> Function(MediaSendResult) captureMediaSend({
    required String transferredDraft,
  }) => (result) async {
    sent.add(result);
  };
}

void main() {
  for (final initiallyMuted in [false, true]) {
    testWidgets(
      'confirmed preview survives source disposal (muted: $initiallyMuted)',
      (tester) async {
        final vm = RecordingComposer();
        final directory = Directory.systemTemp.createTempSync(
          'navo-confirmed-media-',
        );
        final file = File('${directory.path}/photo.jpg')
          ..writeAsStringSync('test');
        addTearDown(() => directory.deleteSync(recursive: true));
        late BuildContext source;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                source = context;
                return const Scaffold();
              },
            ),
          ),
        );
        final result = Completer<MediaSendResult?>();
        final opened = Completer<List<MediaSendItem>>();
        late Future<void> sending;
        await tester.runAsync(() async {
          sending = sendLocalMediaPaths(
            context: source,
            vm: vm,
            paths: [file.path],
            openPreview:
                (_, items, {initialCaption = '', allowWhenOnline = false}) {
                  opened.complete(items);
                  return result.future;
                },
          );
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        expect(opened.isCompleted, isTrue);
        final selected = await opened.future;
        await tester.pumpWidget(const SizedBox());
        vm.dispose();
        await tester.runAsync(() async {
          result.complete(MediaSendResult(items: selected));
          await sending;
        });
        expect(vm.sent, hasLength(1));
      },
    );

    for (final extension in ['jpg', 'png', 'mp4', 'pdf']) {
      testWidgets(
        '$extension sends across picker/preview transitions (initially muted: $initiallyMuted)',
        (tester) async {
          final vm = RecordingComposer();
          final directory = Directory.systemTemp.createTempSync(
            'navo-mobile-media',
          );
          final file = File('${directory.path}/selected.$extension')
            ..writeAsStringSync('test');
          addTearDown(() {
            vm.dispose();
            directory.deleteSync(recursive: true);
          });
          late BuildContext source;
          late StateSetter update;
          var tickersEnabled = !initiallyMuted;
          await tester.pumpWidget(
            MaterialApp(
              home: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return TickerMode(
                    enabled: tickersEnabled,
                    child: Builder(
                      builder: (context) {
                        source = context;
                        return const Scaffold(body: Text('chat'));
                      },
                    ),
                  );
                },
              ),
            ),
          );
          final previewResult = Completer<MediaSendResult?>();
          List<MediaSendItem>? selected;
          late Future<void> operation;
          await tester.runAsync(() async {
            operation = sendLocalMediaPaths(
              context: source,
              vm: vm,
              paths: [file.path],
              openPreview:
                  (_, items, {initialCaption = '', allowWhenOnline = false}) {
                    selected = items;
                    return previewResult.future;
                  },
            );
            await Future<void>.delayed(const Duration(milliseconds: 40));
          });
          expect(selected, hasLength(1));
          update(() => tickersEnabled = false);
          await tester.pump();
          expect(TickerMode.valuesOf(source).enabled, isFalse);
          await tester.runAsync(() async {
            previewResult.complete(MediaSendResult(items: selected!));
            await operation;
          });
          expect(vm.sent, hasLength(1));
          expect(vm.sent.single.items.single.path, file.path);
        },
      );
    }
  }
}
