import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/media_send_sheet.dart';
import 'package:navo/chat/outgoing_media_queue.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'unavailable conversation retains an explicit failed local task',
    () async {
      final vm = ChatViewModel(chatId: 1, title: 'chat', markReadOnOpen: false);
      final send = vm.captureMediaSend(transferredDraft: 'draft');
      vm.dispose();
      await expectLater(
        send(
          MediaSendResult(
            items: [
              MediaSendItem(
                path: '/not-sent.txt',
                kind: ComposerLocalMediaKind.document,
              ),
            ],
          ),
        ),
        throwsA(isA<StateError>()),
      );
      final tasks = OutgoingMediaQueue.shared.jobsFor(
        vm.mediaSendClientId,
        1,
        null,
      );
      expect(tasks, hasLength(1));
      expect(tasks.single.state, LocalMediaSendState.failed);
      OutgoingMediaQueue.shared.cancel(tasks.single);
    },
  );

  testWidgets(
    'retained chats cannot open previews and concurrent drops open only one',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      final navigator = GlobalKey<NavigatorState>();
      final contexts = <BuildContext>[];
      final models = List.generate(
        3,
        (i) =>
            ChatViewModel(chatId: i + 1, title: 'chat', markReadOnOpen: false),
      );
      final directory = Directory.systemTemp.createTempSync('navo-drop-test');
      final file = File('${directory.path}/document.txt')
        ..writeAsStringSync('test');
      addTearDown(() {
        for (final model in models) {
          model.dispose();
        }
        directory.deleteSync(recursive: true);
      });
      Widget page() => Builder(
        builder: (context) {
          if (!contexts.contains(context)) contexts.add(context);
          return const Scaffold(body: Text('chat'));
        },
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            navigatorKey: navigator,
            theme: ThemeData(extensions: [AppColors.light]),
            home: page(),
          ),
        ),
      );
      for (var i = 0; i < 2; i++) {
        unawaited(
          navigator.currentState!.push(
            MaterialPageRoute<void>(builder: (_) => page()),
          ),
        );
        await tester.pumpAndSettle();
      }
      for (var cycle = 0; cycle < 3; cycle++) {
        final pending = <Future<void>>[];
        late Completer<void> previewStarted;
        Future<MediaSendResult?> preview(
          BuildContext context,
          List<MediaSendItem> items, {
          String initialCaption = '',
          bool allowWhenOnline = false,
        }) {
          if (!previewStarted.isCompleted) previewStarted.complete();
          return openMediaSendSheet(
            context,
            items,
            initialCaption: initialCaption,
            allowWhenOnline: allowWhenOnline,
          );
        }

        await tester.runAsync(() async {
          previewStarted = Completer<void>();
          pending.addAll([
            for (var i = 0; i < 3; i++)
              sendLocalMediaPaths(
                context: contexts[i],
                vm: models[i],
                paths: [file.path],
                openPreview: preview,
              ),
            sendLocalMediaPaths(
              context: contexts.last,
              vm: models.last,
              paths: [file.path],
              openPreview: preview,
            ),
          ]);
          await previewStarted.future.timeout(const Duration(seconds: 5));
        });
        await tester.pumpAndSettle();
        expect(find.byType(MediaSendSheet), findsOneWidget);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future.wait(pending).timeout(const Duration(seconds: 5)),
        );
        expect(find.byType(MediaSendSheet, skipOffstage: false), findsNothing);
        expect(MediaSendSheetHost.isOpen, isFalse);
      }
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
