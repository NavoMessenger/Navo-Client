import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/thermal_work_metrics.dart';
import 'package:navo/chat/demand_animation_frame_clock.dart';
import 'package:navo/chat/inline_emoji_paragraph.dart';
import 'package:navo/chat/inline_emoji_playback_coordinator.dart';
import 'package:navo/chat/shared_tgs_repository.dart';
import 'package:navo/chat/tgs_composition_repository.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_image_loader.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  testWidgets(
    'a slow first emoji does not block the next emoji in a paragraph',
    (tester) async {
      final pendingDownload = Completer<Map<String, dynamic>>();
      final requests = <int>[];
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (query, _) {
          requests.add(query['file_id'] as int);
          return pendingDownload.future;
        },
      );
      final center = TdFileCenter.forTesting(client);
      const slowId = 9001;
      const readyId = 9002;
      late Directory directory;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'navo-emoji-independent-',
        );
        final file = await File('${directory.path}/ready.tgs').writeAsBytes(
          GZipEncoder().encode(
            '{"v":"5.5.7","fr":10,"ip":0,"op":300,"w":32,"h":32,"layers":[]}'
                .codeUnits,
          )!,
        );
        expect(center.rememberCompletedPath(readyId, file.path), isTrue);
        final warm = await TgsCompositionRepository.shared.acquire(
          key: '0:$readyId',
          path: file.path,
        );
        warm!.release();
      });
      addTearDown(() async {
        center.clearAllCachedPaths();
        SharedTgsRepository.shared.clearAll();
        TgsCompositionRepository.shared.clearAll();
        await directory.delete(recursive: true);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: InlineEmojiParagraph(
            fileCenter: center,
            text: const TextSpan(
              children: [
                WidgetSpan(child: SizedBox.square(dimension: 24)),
                WidgetSpan(child: SizedBox.square(dimension: 24)),
              ],
            ),
            occurrences: [
              for (final id in [slowId, readyId])
                InlineEmojiPaintOccurrence(
                  customEmojiId: id,
                  size: 24,
                  thumbnail: null,
                  animatedFile: TdFileRef(id: id),
                  sourceKey: InlineEmojiSourceKey(
                    accountSlot: 0,
                    fileId: id,
                    format: InlineEmojiSourceFormat.tgs,
                    physicalSizeBucket: 32,
                    loop: true,
                  ),
                  admitted: true,
                ),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(requests, [slowId]);
      expect(pendingDownload.isCompleted, isFalse);
      expect(SharedTgsRepository.shared.debugSnapshot['placements'], 1);
      await tester.pumpWidget(const SizedBox());
      center.clearAllCachedPaths();
      pendingDownload.complete({});
      await tester.pump(
        SharedTgsRepository.inactiveGrace +
            TgsCompositionRepository.inactiveGrace,
      );
      expect(AnimationFrameClock.shared.listenerCount, 0);
    },
  );

  testWidgets(
    'inline TGS shares frames, skips duplicate paints and sleeps on hidden routes',
    (tester) async {
      late Directory directory;
      late File file;
      const id = 987123;
      const source = InlineEmojiSourceKey(
        accountSlot: 0,
        fileId: id,
        format: InlineEmojiSourceFormat.tgs,
        physicalSizeBucket: 32,
        loop: true,
      );
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('navo-inline-work-');
        file = File('${directory.path}/emoji.tgs');
        await file.writeAsBytes(
          GZipEncoder().encode(
            '{"v":"5.5.7","fr":10,"ip":0,"op":300,"w":32,"h":32,"layers":[]}'
                .codeUnits,
          )!,
        );
        final composition = await TgsCompositionRepository.shared.acquire(
          key: '0:$id',
          path: file.path,
        );
        expect(composition, isNotNull);
        composition!.release();
      });
      TdFileCenter.shared.rememberCompletedPath(id, file.path, accountSlot: 0);
      addTearDown(() async {
        AnimationFrameClock.shared.releaseAll();
        SharedTgsRepository.shared.clearAll();
        TgsCompositionRepository.shared.clearAll();
        TdFileCenter.shared.clearAllCachedPaths();
        await directory.delete(recursive: true);
      });

      Widget paragraph() => InlineEmojiParagraph(
        text: const TextSpan(
          children: [WidgetSpan(child: SizedBox.square(dimension: 24))],
        ),
        occurrences: [
          InlineEmojiPaintOccurrence(
            customEmojiId: id,
            size: 24,
            thumbnail: null,
            sourceKey: source,
            animatedFile: TdFileRef(id: id),
            admitted: true,
          ),
        ],
      );
      Future<void> show(bool enabled) async {
        await tester.pumpWidget(
          MaterialApp(
            home: TickerMode(
              enabled: enabled,
              child: Column(children: [paragraph(), paragraph()]),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        if (enabled) {
          for (
            var attempt = 0;
            attempt < 30 && AnimationFrameClock.shared.listenerCount != 2;
            attempt++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
          }
        }
      }

      await show(false);
      expect(AnimationFrameClock.shared.listenerCount, 0);
      expect(SharedTgsRepository.shared.debugSnapshot['placements'], 0);
      await show(true);
      expect(AnimationFrameClock.shared.listenerCount, 2);
      expect(SharedTgsRepository.shared.debugSnapshot['sources'], 1);
      expect(SharedTgsRepository.shared.debugSnapshot['placements'], 2);
      ThermalWorkMetrics.shared.drain();
      for (var frame = 0; frame < 60; frame++) {
        await tester.pump(const Duration(microseconds: 16667));
      }
      final work = ThermalWorkMetrics.shared.drain();
      expect(
        work['work_tgsPaintNotifications_delta'],
        inInclusiveRange(18, 22),
      );
      expect(work['work_tgsPictureRecords_delta'], lessThanOrEqualTo(11));

      await show(false);
      expect(AnimationFrameClock.shared.listenerCount, 0);
      ThermalWorkMetrics.shared.drain();
      await tester.pump(const Duration(seconds: 1));
      final hiddenWork = ThermalWorkMetrics.shared.drain();
      expect(hiddenWork['work_clockCallbacks_delta'], 0);
      expect(hiddenWork['work_tgsPaintNotifications_delta'], 0);
      await show(true);
      expect(AnimationFrameClock.shared.listenerCount, 2);
      await tester.pumpWidget(const SizedBox());
      expect(AnimationFrameClock.shared.listenerCount, 0);
      await tester.pump(SharedTgsRepository.inactiveGrace);
      // The last shared source returns its composition lease only after its
      // own grace; the composition then has a separate bounded warm lifetime.
      await tester.pump(TgsCompositionRepository.inactiveGrace);
      expect(SharedTgsRepository.shared.debugSnapshot['sources'], 0);
      expect(TgsCompositionRepository.shared.debugSnapshot['entries'], 0);
    },
  );
}
