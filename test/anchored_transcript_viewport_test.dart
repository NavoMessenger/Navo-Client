import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/anchored_transcript_viewport.dart';
import 'package:navo/chat/conversation_session_controller.dart';

void main() {
  for (final count in [4, 40]) {
    testWidgets('a near-tail message jump fills the bottom with $count rows', (
      tester,
    ) async {
      final session = ConversationSessionController();
      final landed = session.dispatch(
        ConversationIntent.message,
        rowId: count - 2,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnchoredTranscriptViewport(
              session: session,
              rowIds: List.generate(count, (index) => index),
              messageIds: (index) => [index],
              contentInsets: const EdgeInsets.only(top: 48, bottom: 72),
              itemBuilder: (_, index) => SizedBox(
                key: ValueKey(index),
                height: 62,
                child: Text('row $index'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await landed, isTrue);
      final viewportBottom = tester
          .getBottomLeft(find.byType(CustomScrollView))
          .dy;
      expect(
        tester.getBottomLeft(find.byKey(ValueKey(count - 1))).dy,
        closeTo(viewportBottom - 72, 1),
      );
      expect(session.exposure!.messageIds, contains(count - 2));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });
  }

  testWidgets(
    'a short drag ending before layout keeps its position in a tall row',
    (tester) async {
      final session = ConversationSessionController();
      final key = GlobalKey<AnchoredTranscriptViewportState>();
      final opening = session.dispatch(ConversationIntent.latest);
      final ids = List.generate(16, (index) => index);
      late StateSetter rebuild;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) {
                rebuild = setState;
                return AnchoredTranscriptViewport(
                  key: key,
                  session: session,
                  rowIds: ids,
                  messageIds: (i) => [ids[i]],
                  itemBuilder: (_, i) => SizedBox(
                    height: i == ids.last ? 1800 : 70,
                    child: Text('message ${ids[i]}'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await opening, isTrue);
      final scroll = key.currentState!.controller;
      key.currentState!.scrollBy(-300);
      await tester.pumpAndSettle();
      final initial = scroll.offset;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(CustomScrollView)),
      );
      await gesture.moveBy(
        const Offset(0, 45),
        timeStamp: const Duration(milliseconds: 250),
      );
      await gesture.moveBy(
        const Offset(0, 90),
        timeStamp: const Duration(milliseconds: 650),
      );
      await gesture.up(timeStamp: const Duration(milliseconds: 950));
      final landed = scroll.offset;
      expect(landed, lessThan(initial - 40));
      rebuild(() {});
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(landed, 1));
      expect(session.exposure?.messageIds, contains(ids.last));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('zero-width layout cannot reveal or publish exposure', (
    tester,
  ) async {
    final session = ConversationSessionController();
    var width = 0.0;
    late StateSetter resize;
    final opening = session.dispatch(ConversationIntent.latest);
    final pane = AnchoredTranscriptViewport(
      session: session,
      rowIds: const [1, 2, 3],
      messageIds: (i) => [i + 1],
      itemBuilder: (_, i) => const SizedBox(height: 80),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          child: StatefulBuilder(
            builder: (_, setState) {
              resize = setState;
              return SizedBox(width: width, height: 400, child: pane);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(session.hasReadableContent, isFalse);
    expect(session.exposure, isNull);
    await tester.pump(const Duration(seconds: 5));
    expect(session.phase, ConversationPhase.positioning);
    expect(session.failure, isNull);
    resize(() => width = 320);
    await tester.pumpAndSettle();
    expect(session.hasReadableContent, isTrue);
    expect(await opening, isTrue);
    expect(session.exposure!.messageIds, contains(3));
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
  testWidgets(
    'covered pane waits for usable height, then restores a shortened row',
    (tester) async {
      final session = ConversationSessionController();
      final opening = session.dispatch(
        ConversationIntent.restore,
        rowId: 15,
        offset: -120,
      );
      var height = 140.0;
      late StateSetter resize;
      final pane = AnchoredTranscriptViewport(
        session: session,
        rowIds: List.generate(30, (i) => i),
        messageIds: (i) => [i],
        contentInsets: const EdgeInsets.only(top: 84, bottom: 72),
        itemBuilder: (_, i) => const SizedBox(height: 48),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            child: StatefulBuilder(
              builder: (_, setState) {
                resize = setState;
                return SizedBox(height: height, child: pane);
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 5));
      expect(session.failure, isNull);
      expect(session.exposure, isNull);
      resize(() => height = 440);
      await tester.pumpAndSettle();
      expect(session.exposure?.messageIds, contains(15));
      expect(await opening, isTrue);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  for (final intent in [
    ConversationIntent.unread,
    ConversationIntent.message,
  ]) {
    testWidgets(
      'disappearing row cannot leave a stuck or false $intent landing',
      (tester) async {
        final session = ConversationSessionController();
        final result = session.dispatch(intent, rowId: 999);
        await tester.pumpWidget(
          MaterialApp(
            home: AnchoredTranscriptViewport(
              session: session,
              rowIds: const [1, 2, 3],
              messageIds: (i) => [i + 1],
              itemBuilder: (_, i) => const SizedBox(height: 60),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(session.phase, isNot(ConversationPhase.positioning));
        if (intent == ConversationIntent.unread) {
          expect(await result, isTrue);
          expect(session.hasReadableContent, isTrue);
          expect(session.exposure?.messageIds, contains(3));
        } else {
          expect(await result, isFalse);
          expect(session.hasReadableContent, isFalse);
        }
        await tester.pumpWidget(const SizedBox());
        session.dispose();
      },
    );
  }

  testWidgets(
    'album regrouping re-resolves the exact message before revealing',
    (tester) async {
      final session = ConversationSessionController();
      session.dataSource = ConversationSessionDataSource(
        rowForMessage: (id) => id == 8 ? 'album' : null,
        loadMessage: (_, _) async => fail('must not refetch'),
        loadLatest: (_) async => fail('must not fall back'),
        needsLatestWindow: () => false,
        latestCommitted: () {},
      );
      final result = session.dispatch(
        ConversationIntent.message,
        rowId: 'old',
        messageId: 8,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AnchoredTranscriptViewport(
            session: session,
            rowIds: const ['album', 'other'],
            messageIds: (i) => i == 0 ? [7, 8] : [9],
            itemBuilder: (_, i) => const SizedBox(height: 100),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(session.exposure?.messageIds, contains(8));
      expect(await result, isTrue);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('tail rows actually paint after hidden initial layout', (
    tester,
  ) async {
    final session = ConversationSessionController();
    final boundary = GlobalKey();
    final opening = session.dispatch(ConversationIntent.latest);
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: boundary,
          child: ListenableBuilder(
            listenable: session,
            builder: (_, _) => Opacity(
              opacity: session.hasReadableContent ? 1 : 0,
              child: AnchoredTranscriptViewport(
                session: session,
                rowIds: List.generate(100, (i) => i),
                messageIds: (i) => [i],
                itemBuilder: (_, i) => const SizedBox(
                  height: 100,
                  child: RepaintBoundary(child: ColoredBox(color: Colors.red)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await opening, isTrue);
    expect(session.hasReadableContent, isTrue);
    final image =
        (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary)
            .toImageSync();
    final bytes = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    final offset = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
    expect(bytes.getUint8(offset), 244);
    expect(bytes.getUint8(offset + 1), 67);
    image.dispose();
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
  testWidgets(
    'far in-memory jump animates locally; Reduce Motion lands directly',
    (tester) async {
      final session = ConversationSessionController();
      var reduceMotion = false;
      late StateSetter update;
      final opening = session.dispatch(ConversationIntent.latest);
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduceMotion),
                child: AnchoredTranscriptViewport(
                  session: session,
                  rowIds: List.generate(200, (i) => i),
                  messageIds: (i) => [i],
                  itemBuilder: (_, i) =>
                      SizedBox(height: 70, child: Text('animated $i')),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await opening, isTrue);
      final jump = session.dispatch(
        ConversationIntent.message,
        rowId: 40,
        animate: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(session.phase, ConversationPhase.positioning);
      await tester.pumpAndSettle();
      expect(await jump, isTrue);
      expect(tester.getTopLeft(find.text('animated 40')).dy, closeTo(265, 1));
      update(() => reduceMotion = true);
      await tester.pump();
      final reduced = session.dispatch(
        ConversationIntent.message,
        rowId: 140,
        animate: true,
      );
      await tester.pump();
      await tester.pump();
      expect(session.phase, ConversationPhase.readable);
      expect(await reduced, isTrue);
      expect(tester.getTopLeft(find.text('animated 140')).dy, closeTo(265, 1));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets(
    'keyboard scrolling cancels following and is not undone by layout',
    (tester) async {
      final session = ConversationSessionController();
      final key = GlobalKey<AnchoredTranscriptViewportState>();
      final opening = session.dispatch(ConversationIntent.latest);
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            height: 400,
            child: AnchoredTranscriptViewport(
              key: key,
              session: session,
              rowIds: List.generate(80, (i) => i),
              messageIds: (i) => [i],
              itemBuilder: (_, i) =>
                  SizedBox(height: 90, child: Text('key $i')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await opening, isTrue);
      final old = key.currentState!.controller.offset;
      key.currentState!.scrollBy(-200);
      await tester.pumpAndSettle();
      expect(key.currentState!.controller.offset, closeTo(old - 200, 1));
      expect(session.followingLatest, isFalse);
      expect(session.command, isNull);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('mouse wheel takes ownership before the tail can snap back', (
    tester,
  ) async {
    final session = ConversationSessionController();
    final key = GlobalKey<AnchoredTranscriptViewportState>();
    final opening = session.dispatch(ConversationIntent.latest);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 400,
          child: AnchoredTranscriptViewport(
            key: key,
            session: session,
            rowIds: List.generate(80, (i) => i),
            messageIds: (i) => [i],
            itemBuilder: (_, i) =>
                SizedBox(height: 90, child: Text('wheel $i')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await opening, isTrue);
    final before = key.currentState!.controller.offset;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(CustomScrollView)),
        scrollDelta: const Offset(0, -180),
      ),
    );
    await tester.pumpAndSettle();
    expect(key.currentState!.controller.offset, lessThan(before));
    expect(session.followingLatest, isFalse);
    expect(session.command, isNull);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
    'seeded resize and media growth preserve tail and actual target geometry',
    (tester) async {
      final random = Random(9035);
      final session = ConversationSessionController();
      var heights = List<double>.generate(
        100,
        (_) => 30 + random.nextInt(320).toDouble(),
      );
      var viewportHeight = 450.0;
      late StateSetter update;
      final first = session.dispatch(ConversationIntent.latest);
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topCenter,
            child: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return SizedBox(
                  height: viewportHeight,
                  child: AnchoredTranscriptViewport(
                    session: session,
                    rowIds: List.generate(heights.length, (i) => i),
                    contentInsets: const EdgeInsets.only(top: 48, bottom: 24),
                    messageIds: (i) => [i << 20],
                    itemBuilder: (_, i) =>
                        SizedBox(height: heights[i], child: Text('seed $i')),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await first, isTrue);
      for (var iteration = 0; iteration < 12; iteration++) {
        update(() {
          viewportHeight = 300 + random.nextInt(260).toDouble();
          heights = [...heights];
          heights[heights.length - 1] = 30 + random.nextInt(450).toDouble();
        });
        await tester.pump(
          Duration(milliseconds: [100, 500, 2000][iteration % 3]),
        );
        await tester.pumpAndSettle();
        expect(session.exposure!.atLatest, isTrue);
        expect(tester.takeException(), isNull);
      }
      final target = session.dispatch(ConversationIntent.message, rowId: 40);
      await tester.pumpAndSettle();
      expect(await target, isTrue);
      final available = viewportHeight - 72;
      final expectedTop =
          48 + ((available - heights[40]) / 2).clamp(0.0, available);
      expect(
        tester.getTopLeft(find.text('seed 40')).dy,
        closeTo(expectedTop, 1),
      );
      final row = session.exposure!.rows.first;
      update(() {
        heights = [...heights];
        heights[39] += 120;
      });
      await tester.pumpAndSettle();
      expect(session.exposure!.rows.first.rowId, row.rowId);
      expect(session.exposure!.rows.first.offset, closeTo(row.offset, 1));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('reading survives prepend, height changes, and pivot deletion', (
    tester,
  ) async {
    final session = ConversationSessionController();
    var ids = List<Object>.generate(80, (i) => i + 40);
    var growth = 0.0;
    late StateSetter update;
    final key = GlobalKey<AnchoredTranscriptViewportState>();
    unawaitedResult(session.dispatch(ConversationIntent.unread, rowId: 80));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return AnchoredTranscriptViewport(
                key: key,
                session: session,
                rowIds: ids,
                messageIds: (i) => [ids[i] as int],
                itemBuilder: (_, i) => SizedBox(
                  height: ids[i] == 79 ? 70 + growth : 70,
                  child: Text('entry ${ids[i]}'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(session.phase, ConversationPhase.readable);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
    await tester.pumpAndSettle();
    final anchor = session.exposure!.rows.first;
    final y = tester.getTopLeft(find.text('entry ${anchor.rowId}')).dy;
    update(() {
      ids = List.generate(120, (i) => i);
      growth = 130;
    });
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('entry ${anchor.rowId}')).dy,
      closeTo(y, 1),
    );
    expect(session.followingLatest, isFalse);
    update(() => ids = ids.where((id) => id != 80).toList());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(session.exposure!.rows, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
    'command replacement and scope replacement reject old completion',
    (tester) async {
      final session = ConversationSessionController();
      const a = ConversationScope(accountId: 'a', clientId: 1, chatId: 1);
      const b = ConversationScope(accountId: 'b', clientId: 2, chatId: 1);
      session.changeScope(a);
      final old = session.dispatch(ConversationIntent.message, rowId: 1000);
      final replacement = session.dispatch(
        ConversationIntent.message,
        rowId: 40,
      );
      expect(await old, isFalse);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnchoredTranscriptViewport(
              session: session,
              rowIds: List.generate(100, (i) => i),
              messageIds: (i) => [i << 20],
              itemBuilder: (_, i) => SizedBox(height: 70, child: Text('$i')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await replacement, isTrue);
      final previous = session.exposure!;
      session.changeScope(b);
      session.commitLayout(previous, landed: true);
      expect(session.hasReadableContent, isFalse);
      expect(session.exposure, isNull);
      final latest = session.dispatch(ConversationIntent.latest);
      await tester.pumpAndSettle();
      expect(await latest, isTrue);
      expect(session.exposure!.messageIds, contains(99 << 20));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('layout error keeps readable rows and next command recovers', (
    tester,
  ) async {
    final session = ConversationSessionController();
    final first = session.dispatch(ConversationIntent.latest);
    final key = GlobalKey<AnchoredTranscriptViewportState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnchoredTranscriptViewport(
            key: key,
            session: session,
            rowIds: List.generate(30, (i) => i),
            messageIds: (i) => [i],
            itemBuilder: (_, i) => SizedBox(height: 70, child: Text('$i')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await first, isTrue);
    final position = key.currentState!.controller.position;
    final failed = session.dispatch(ConversationIntent.message, rowId: 999);
    session.fail(session.version, ConversationFailure.network);
    expect(await failed, isFalse);
    await tester.pumpAndSettle();
    expect(session.hasReadableContent, isTrue);
    expect(identical(position, key.currentState!.controller.position), isTrue);
    final next = session.dispatch(ConversationIntent.message, rowId: 10);
    await tester.pumpAndSettle();
    expect(await next, isTrue);
    expect(identical(position, key.currentState!.controller.position), isTrue);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
  testWidgets('far target mounts directly and layout changes keep its anchor', (
    tester,
  ) async {
    final session = ConversationSessionController();
    final key = GlobalKey<AnchoredTranscriptViewportState>();
    final ids = List<Object>.generate(400, (i) => i);
    var height = 60.0;
    late StateSetter update;
    final landed = session.dispatch(ConversationIntent.message, rowId: 300);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return SizedBox(
                height: 400,
                child: AnchoredTranscriptViewport(
                  key: key,
                  session: session,
                  rowIds: ids,
                  cacheExtent: 200,
                  messageIds: (i) => [i],
                  itemBuilder: (_, i) =>
                      SizedBox(height: height, child: Text('row $i')),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      session.phase,
      ConversationPhase.readable,
      reason:
          'exposure=${session.exposure?.rows.map((r) => (r.rowId, r.offset)).toList()} pixels=${key.currentState?.controller.offset}',
    );
    expect(await landed, isTrue);
    expect(session.visible.value!.messageIds, contains(300));
    expect(find.text('row 0'), findsNothing);
    final readingRow = session.exposure!.rows.first.rowId;
    final before = tester.getTopLeft(find.text('row $readingRow')).dy;
    update(() => height = 100);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('row $readingRow')).dy,
      closeTo(before, 1),
    );
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
    'tail anchor follows new rows without estimating history height',
    (tester) async {
      final session = ConversationSessionController();
      var ids = List<Object>.generate(30, (i) => i);
      late StateSetter update;
      final landed = session.dispatch(ConversationIntent.latest);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return SizedBox(
                  height: 300,
                  child: AnchoredTranscriptViewport(
                    session: session,
                    rowIds: ids,
                    messageIds: (i) => [i],
                    itemBuilder: (_, i) => SizedBox(
                      height: i.isEven ? 30 : 180,
                      child: Text('row $i'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await landed, isTrue);
      expect(session.exposure!.atLatest, isTrue);
      update(() => ids = List.generate(31, (i) => i));
      await tester.pumpAndSettle();
      expect(session.exposure!.messageIds, contains(30));
      expect(session.exposure!.atLatest, isTrue);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('reports drag and programmatic scroll activity', (tester) async {
    final session = ConversationSessionController();
    final key = GlobalKey<AnchoredTranscriptViewportState>();
    final activity = <bool>[];
    final landed = session.dispatch(ConversationIntent.latest);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 300,
          child: AnchoredTranscriptViewport(
            key: key,
            session: session,
            rowIds: List<Object>.generate(40, (i) => i),
            messageIds: (i) => [i],
            onScrollActivityChanged: activity.add,
            itemBuilder: (_, i) => SizedBox(height: 80, child: Text('item $i')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await landed, isTrue);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(CustomScrollView)),
    );
    await gesture.moveBy(const Offset(0, 120));
    await tester.pump();
    expect(activity.last, isTrue);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(activity.last, isFalse);

    key.currentState!.scrollBy(-120, animated: true);
    expect(activity.last, isTrue);
    await tester.pumpAndSettle();
    expect(activity.last, isFalse);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
}

void unawaitedResult(Future<bool> future) {
  future.then((_) {});
}
