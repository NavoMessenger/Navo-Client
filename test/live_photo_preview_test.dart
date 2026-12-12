import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/gallery/live_photo_player.dart';
import 'package:navo/chat/gallery/live_photo_service.dart';
import 'package:navo/chat/gallery/local_live_photo_preview.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';

class PreviewSession extends LivePhotoSession {
  final pending = Completer<File>();
  int loads = 0;
  @override
  bool isLive(LivePhotoSource source) => true;
  @override
  Future<bool> inspect(LivePhotoSource source) async => true;
  @override
  Future<File> video(LivePhotoSource source) {
    loads++;
    return pending.future;
  }
}

void main() {
  testWidgets(
    'an occluding route invalidates pending preview and returning reloads it',
    (tester) async {
      final pending = <Completer<File>>[];
      final navigator = GlobalKey<NavigatorState>();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: LivePhotoPlayer(
            load: () {
              final result = Completer<File>();
              pending.add(result);
              return result.future;
            },
            placeholder: const SizedBox(),
          ),
        ),
      );
      expect(pending, hasLength(1));
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('editor')),
        ),
      );
      await tester.pumpAndSettle();
      pending.first.complete(File('/must-not-open.mp4'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(pending, hasLength(2));
      await tester.pumpWidget(const SizedBox());
      pending.last.complete(File('/must-not-open-either.mp4'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  testWidgets(
    'per-photo toggle survives preview recreation and removal is explicit',
    (tester) async {
      final image = File('/tmp/navo-live-preview-not-decoded.png');
      final session = PreviewSession();
      final source = LivePhotoSource(path: image.path);
      var removed = 0;
      Widget host() => MaterialApp(
        home: LocalLivePhotoPreview(
          source: source,
          session: session,
          onRemove: () => removed++,
        ),
      );
      await tester.pumpWidget(host());
      await tester.pump();
      expect(session.enabled(source), isFalse);
      expect(session.loads, 0);
      final toggle = find.byType(NavoGlassSwitch);
      await tester.tap(toggle);
      await tester.pump();
      expect(session.enabled(source), isTrue);
      expect(session.loads, 1);
      await tester.tap(toggle);
      await tester.pump();
      expect(session.enabled(source), isFalse);
      expect(find.byType(LivePhotoPlayer), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(host());
      await tester.pump();
      expect(session.enabled(source), isFalse);
      expect(session.loads, 1);
      expect(removed, 0);
      await tester.pumpWidget(const SizedBox());
      session.pending.complete(image);
      session.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'background invalidates pending playback; resume loads anew; dispose prevents late controller',
    (tester) async {
      final pending = <Completer<File>>[];
      Future<File> load() {
        final result = Completer<File>();
        pending.add(result);
        return result.future;
      }

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(
          home: LivePhotoPlayer(load: load, placeholder: const SizedBox()),
        ),
      );
      expect(pending.length, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      pending.first.complete(File('/not-opened.mp4'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(pending.length, 2);
      await tester.pumpWidget(const SizedBox());
      pending.last.complete(File('/not-opened.mp4'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('failed preview offers a retry', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: LivePhotoPlayer(
          load: () async {
            calls++;
            throw const FileSystemException('Unavailable');
          },
          placeholder: const SizedBox(),
        ),
      ),
    );
    await tester.pump();
    expect(calls, 1);
    await tester.tap(find.text(AppStrings.t('galleryLiveFailed')));
    await tester.pump();
    expect(calls, 2);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  testWidgets(
    'Android Live Photo preview keeps the existing texture safety guard',
    (tester) async {
      var loads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: LivePhotoPlayer(
            load: () async {
              loads++;
              return File('/unused.mp4');
            },
            placeholder: const Text('poster'),
          ),
        ),
      );
      await tester.pump();
      expect(loads, 0);
      expect(find.text('poster'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
