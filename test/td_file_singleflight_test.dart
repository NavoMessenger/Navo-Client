import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_image_loader.dart';

void main() {
  test('image load intents keep thumbnails ahead of previews', () {
    expect(
      MediaImageLoadIntent.thumbnail.priority,
      greaterThan(MediaImageLoadIntent.visiblePreview.priority),
    );
    expect(
      MediaImageLoadIntent.visiblePreview.priority,
      greaterThan(MediaImageLoadIntent.prefetchPreview.priority),
    );
    expect(MediaImageLoadIntent.thumbnail.retries, greaterThan(0));
    expect(
      MediaImageLoadIntent.thumbnail.timeout,
      lessThan(MediaImageLoadIntent.fullResolution.timeout),
    );
  });

  test(
    'image scheduler bounds previews and prioritizes visible work',
    () async {
      final scheduler = MediaImageDownloadScheduler(maxConcurrent: 1);
      final firstBarrier = Completer<void>();
      final events = <String>[];

      final first = scheduler.schedule(
        MediaImageLoadIntent.visiblePreview,
        () async {
          events.add('first');
          await firstBarrier.future;
        },
      );
      final prefetch = scheduler.schedule(
        MediaImageLoadIntent.prefetchPreview,
        () async => events.add('prefetch'),
      );
      final visible = scheduler.schedule(
        MediaImageLoadIntent.visiblePreview,
        () async => events.add('visible'),
      );

      expect(scheduler.activeCount, 1);
      expect(scheduler.pendingCount, 2);
      firstBarrier.complete();
      await first;
      await visible;
      await prefetch;
      expect(events, ['first', 'visible', 'prefetch']);
    },
  );

  test('image scheduler never queues thumbnails behind previews', () async {
    final scheduler = MediaImageDownloadScheduler(maxConcurrent: 1);
    final barrier = Completer<void>();
    final preview = scheduler.schedule(
      MediaImageLoadIntent.visiblePreview,
      () => barrier.future,
    );
    var thumbnailRan = false;
    await scheduler.schedule(MediaImageLoadIntent.thumbnail, () async {
      thumbnailRan = true;
    });

    expect(thumbnailRan, isTrue);
    barrier.complete();
    await preview;
  });

  test(
    'motion delays only offscreen prefetch, not visible or full-size requests',
    () async {
      var moving = true;
      final idle = <void Function()>[];
      final events = <String>[];
      final scheduler = MediaImageDownloadScheduler(
        maxConcurrent: 1,
        isTransitioning: () => moving,
        scheduleAfterMotion: idle.add,
      );
      final prefetch = scheduler.schedule(
        MediaImageLoadIntent.prefetchPreview,
        () async => events.add('prefetch'),
      );
      final visible = scheduler.schedule(
        MediaImageLoadIntent.visiblePreview,
        () async => events.add('visible'),
      );
      await visible;
      await scheduler.schedule(
        MediaImageLoadIntent.thumbnail,
        () async => events.add('thumb'),
      );
      await scheduler.schedule(
        MediaImageLoadIntent.fullResolution,
        () async => events.add('full'),
      );
      expect(events, ['visible', 'thumb', 'full']);
      expect(idle, hasLength(1));
      moving = false;
      idle.single();
      await prefetch;
      expect(events.last, 'prefetch');
    },
  );

  group('TdFileSingleFlight', () {
    test('shares one future and starts work once per key', () async {
      final flights = TdFileSingleFlight();
      var starts = 0;
      late TdFileSingleFlightCompletion completion;

      final first = flights.run(
        '0:42',
        timeout: const Duration(seconds: 1),
        start: (value) async {
          starts++;
          completion = value;
        },
      );
      final second = flights.run(
        '0:42',
        timeout: const Duration(seconds: 1),
        start: (_) async => starts++,
      );

      expect(identical(first, second), isTrue);
      expect(starts, 1);
      expect(flights.activeCount, 1);

      completion.complete('/tmp/file');
      expect(await first, '/tmp/file');
      expect(await second, '/tmp/file');
      expect(flights.activeCount, 0);
    });

    test('start failure completes and removes the flight', () async {
      final flights = TdFileSingleFlight();
      final result = flights.run(
        '0:7',
        timeout: const Duration(seconds: 1),
        start: (_) async => throw StateError('send failed'),
      );

      expect(await result, isNull);
      expect(flights.activeCount, 0);
    });

    test('timeout removes the flight and permits a retry', () async {
      final flights = TdFileSingleFlight();
      var starts = 0;
      final timedOut = flights.run(
        '0:9',
        timeout: const Duration(milliseconds: 10),
        start: (_) async => starts++,
      );

      expect(await timedOut, isNull);
      expect(flights.activeCount, 0);

      late TdFileSingleFlightCompletion retryCompletion;
      final retry = flights.run(
        '0:9',
        timeout: const Duration(seconds: 1),
        start: (value) async {
          starts++;
          retryCompletion = value;
        },
      );
      retryCompletion.complete('/tmp/retry');

      expect(await retry, '/tmp/retry');
      expect(starts, 2);
      expect(flights.activeCount, 0);
    });

    test('late completion cannot finish a replacement flight', () async {
      final flights = TdFileSingleFlight();
      late TdFileSingleFlightCompletion staleCompletion;
      final stale = flights.run(
        '0:11',
        timeout: const Duration(milliseconds: 10),
        start: (value) async => staleCompletion = value,
      );
      expect(await stale, isNull);

      late TdFileSingleFlightCompletion currentCompletion;
      final current = flights.run(
        '0:11',
        timeout: const Duration(seconds: 1),
        start: (value) async => currentCompletion = value,
      );
      staleCompletion.complete('/tmp/stale');
      expect(currentCompletion.isActive, isTrue);
      currentCompletion.complete('/tmp/current');

      expect(await current, '/tmp/current');
      expect(flights.activeCount, 0);
    });

    test('account cleanup only completes matching keys', () async {
      final flights = TdFileSingleFlight();
      late TdFileSingleFlightCompletion otherSlot;
      final oldAccount = flights.run(
        '0:1',
        timeout: const Duration(seconds: 1),
        start: (_) async {},
      );
      final currentAccount = flights.run(
        '1:1',
        timeout: const Duration(seconds: 1),
        start: (value) async => otherSlot = value,
      );

      flights.clearWhere((key) => key.startsWith('0:'));
      expect(await oldAccount, isNull);
      expect(flights.activeCount, 1);

      otherSlot.complete('/tmp/current');
      expect(await currentAccount, '/tmp/current');
      expect(flights.activeCount, 0);
    });
  });
}
