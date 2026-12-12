import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/thermal_work_metrics.dart';
import 'package:navo/app/visual_resource_admission.dart';
import 'package:navo/chat/animated_sticker_view.dart';
import 'package:navo/chat/custom_emoji_frame_cache.dart';
import 'package:navo/chat/shared_tgs_repository.dart';
import 'package:navo/chat/tgs_composition_repository.dart';
import 'package:navo/media/animation_playback_scheduler.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_image_loader.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  for (final mode in [
    AnimationPlaybackMode.loop,
    AnimationPlaybackMode.oncePerVisibility,
  ]) {
    testWidgets(
      'warm $mode lease resumes after leaving and reentering viewport',
      (tester) async {
        SharedTgsRepository.shared.clearAll();
        TgsCompositionRepository.shared.clearAll();
        AnimationFrameClock.shared.releaseAll();
        late Directory directory;
        late File file;
        await tester.runAsync(() async {
          directory = await Directory.systemTemp.createTemp(
            'navo-visible-tgs-',
          );
          file = File('${directory.path}/emoji.tgs');
          await file.writeAsBytes(
            GZipEncoder().encode(
              '{"v":"5.5.7","fr":10,"ip":0,"op":300,"w":32,"h":32,"layers":[{"ty":1,"sw":32,"sh":32,"sc":"#ff0000","ks":{"o":{"k":100},"r":{"k":0},"p":{"k":[0,0]},"a":{"k":[0,0]},"s":{"k":[100,100]}},"ip":0,"op":300,"st":0}]}'
                  .codeUnits,
            )!,
          );
        });
        addTearDown(() async {
          SharedTgsRepository.shared.clearAll();
          TgsCompositionRepository.shared.clearAll();
          AnimationFrameClock.shared.releaseAll();
          VisualResourceAdmission.shared.setOpen(true);
          TdFileCenter.shared.clearAllCachedPaths();
          if (await directory.exists()) await directory.delete(recursive: true);
        });
        final id = mode == AnimationPlaybackMode.loop ? 87651 : 87652;
        var completedCalls = 0;
        await tester.runAsync(() async {
          final composition = await TgsCompositionRepository.shared.acquire(
            key: '${TdClient.shared.activeSlot}:$id',
            path: file.path,
          );
          expect(composition, isNotNull);
          composition!.release();
        });
        TdFileCenter.shared.rememberCompletedPath(id, file.path);
        Future<void> show(bool active, {bool tickers = true}) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Center(
                child: SizedBox.square(
                  dimension: 64,
                  child: TickerMode(
                    enabled: tickers,
                    child: AnimatedStickerView(
                      file: TdFileRef(id: id),
                      active: active,
                      playbackMode: mode,
                      playbackCycle: 12345,
                      releaseImmediately: true,
                      onCompleted: () => completedCalls++,
                    ),
                  ),
                ),
              ),
            ),
          );
          for (var attempt = 0; attempt < 50; attempt++) {
            await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 20));
            });
            await tester.pump();
            if (!active ||
                tester
                    .widgetList<CustomPaint>(find.byType(CustomPaint))
                    .any(
                      (p) =>
                          p.painter.runtimeType.toString() ==
                          '_SharedTgsPainter',
                    )) {
              break;
            }
          }
        }

        Future<int> paintedAlpha() async {
          final dynamic painter = tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .firstWhere(
                (p) => p.painter.runtimeType.toString() == '_SharedTgsPainter',
              )
              .painter;
          final SharedTgsLease lease = painter.lease;
          final recorder = ui.PictureRecorder();
          lease.paint(Canvas(recorder), const Rect.fromLTWH(0, 0, 32, 32));
          final picture = recorder.endRecording();
          final result = await tester.runAsync(() async {
            final image = await picture.toImage(32, 32);
            final bytes = await image.toByteData();
            final alpha = bytes!.getUint8((16 * 32 + 16) * 4 + 3);
            image.dispose();
            return alpha;
          });
          picture.dispose();
          return result!;
        }

        await show(true);
        expect(SharedTgsRepository.shared.debugSnapshot['placements'], 1);
        expect(AnimationFrameClock.shared.listenerCount, 1);
        expect(await paintedAlpha(), greaterThan(0));
        ThermalWorkMetrics.shared.drain();
        for (var frame = 0; frame < 60; frame++) {
          await tester.pump(const Duration(microseconds: 16667));
        }
        final work = ThermalWorkMetrics.shared.drain();
        expect(
          work['work_tgsPaintNotifications_delta'],
          inInclusiveRange(9, 11),
          reason:
              'A 10fps source must not repaint on every 30fps clock delivery.',
        );
        await show(true, tickers: false);
        expect(AnimationFrameClock.shared.listenerCount, 0);
        expect(await paintedAlpha(), 0);
        await tester.pump(const Duration(milliseconds: 200));
        expect(AnimationFrameClock.shared.listenerCount, 0);
        await show(true);
        expect(AnimationFrameClock.shared.listenerCount, 1);
        expect(await paintedAlpha(), greaterThan(0));
        // A retained route hides via TickerMode without changing active.
        await show(true, tickers: false);
        await tester.pump(const Duration(seconds: 3));
        expect(SharedTgsRepository.shared.debugSnapshot['placements'], 0);
        expect(AnimationFrameClock.shared.listenerCount, 0);
        await show(true);
        expect(AnimationFrameClock.shared.listenerCount, 1);
        expect(await paintedAlpha(), greaterThan(0));
        await show(false);
        expect(
          SharedTgsRepository.shared.debugSnapshot['placements'],
          1,
          reason: 'hidden lease remains warm during the grace period',
        );
        expect(AnimationFrameClock.shared.listenerCount, 0);
        expect(await paintedAlpha(), 0);
        await show(true);
        expect(
          AnimationFrameClock.shared.listenerCount,
          1,
          reason:
              'returning message must restore painting, even with a warm lease',
        );
        expect(await paintedAlpha(), greaterThan(0));
        await show(false);
        await tester.pump(const Duration(seconds: 3));
        expect(SharedTgsRepository.shared.debugSnapshot['placements'], 0);
        await show(true);
        expect(AnimationFrameClock.shared.listenerCount, 1);
        expect(await paintedAlpha(), greaterThan(0));
        VisualResourceAdmission.shared.setOpen(false);
        expect(SharedTgsRepository.shared.debugSnapshot['placements'], 0);
        VisualResourceAdmission.shared.setOpen(true);
        await show(true);
        expect(AnimationFrameClock.shared.listenerCount, 1);
        expect(await paintedAlpha(), greaterThan(0));
        if (mode == AnimationPlaybackMode.oncePerVisibility) {
          await tester.pump(const Duration(seconds: 31));
          expect(completedCalls, 1);
          expect(AnimationFrameClock.shared.listenerCount, 0);
          expect(await paintedAlpha(), greaterThan(0));
          await show(true, tickers: false);
          await show(true);
          await tester.pump(const Duration(seconds: 1));
          expect(completedCalls, 1);
          expect(AnimationFrameClock.shared.listenerCount, 0);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        SharedTgsRepository.shared.clearAll();
        TgsCompositionRepository.shared.clearAll();
        await tester.runAsync(() => directory.delete(recursive: true));
      },
    );
  }
}
