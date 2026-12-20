import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/app/page_transitions.dart';
import 'package:navo/chat/live_message_motion.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/adaptive_glass.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/navo_motion.dart';

Widget host(
  Widget child, {
  GlassPerformanceMode mode = GlassPerformanceMode.effects,
  GlassPerformanceTier tier = GlassPerformanceTier.standard,
  bool reduced = false,
  bool active = true,
  bool limited = false,
  TargetPlatform platform = TargetPlatform.android,
}) => MaterialApp(
  theme: ThemeData(platform: platform),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: GlassPerformanceScope(
      mode: mode,
      quality: glass.GlassQuality.standard,
      frostEnabled: false,
      motionTier: tier,
      motionLimited: limited,
      child: TickerMode(
        enabled: active,
        child: Center(child: child),
      ),
    ),
  ),
);
void main() {
  test('gesture origins are scoped to dispatch and cleared on errors', () {
    final ledger = LiveMessageMotion();
    expect(
      () => ledger.fromGesture(const Offset(10, 20), () {
        ledger.dispatch(1);
        throw StateError('cancel');
      }),
      throwsStateError,
    );
    ledger.dispatch(2);
    ledger.arrive(1, outgoing: true, sendingId: 1);
    ledger.arrive(2, outgoing: true, sendingId: 2);
    expect(ledger.take(1)?.origin, const Offset(10, 20));
    expect(ledger.take(2)!.origin, isNull);
  });
  test('selects send motion without changing message text', () {
    for (final entry in {
      'messagePhoto': SendShape.photo,
      'messageSticker': SendShape.sticker,
      'messageVoiceNote': SendShape.voice,
      'messageDocument': SendShape.file,
      'messageAudio': SendShape.voice,
      'messageVideoNote': SendShape.video,
      'messageVideo': SendShape.video,
      'messageAnimation': SendShape.video,
      'messageAnimatedEmoji': SendShape.sticker,
      'messageText': SendShape.text,
    }.entries) {
      const original = 't.me/hello @hello';
      final m = ChatMessage(
        id: 1,
        isOutgoing: true,
        text: original,
        date: 1,
        contentType: entry.key,
      );
      expect(messageSendShape(m), entry.value);
      expect(m.text, original);
    }
    final m = ChatMessage(id: 2, isOutgoing: true, text: 'a\nb', date: 1);
    expect(messageSendShape(m), SendShape.paragraph);
    m.replyToMessageId = 1;
    expect(messageSendShape(m), SendShape.reply);
    m.forwardFromUserId = 2;
    expect(messageSendShape(m), SendShape.forward);
  });

  test('dispatch, merge and ack consume one motion on the stable row', () {
    var elapsed = Duration.zero;
    final ledger = LiveMessageMotion(now: () => elapsed);
    ledger.dispatch(1, origin: const Offset(5, 10));
    ledger.arrive(100, outgoing: true, sendingId: 1);
    expect(ledger.take(100)?.origin, const Offset(5, 10));
    ledger.arrive(100, outgoing: true, sendingId: 1);
    expect(ledger.take(100), isNull);
    ledger.arrive(102, outgoing: true, sendingId: 42);
    expect(ledger.take(102), isNull);
    ledger.arrive(103, outgoing: false);
    elapsed += const Duration(milliseconds: 500);
    expect(ledger.take(103), isNull);
    ledger.dispatch(2);
    elapsed += const Duration(seconds: 3);
    ledger.arrive(104, outgoing: true, sendingId: 2);
    expect(ledger.take(104), isNull);
    for (var i = 0; i < 100; i++) {
      ledger.arrive(i, outgoing: false);
    }
    expect(List.generate(100, ledger.take).nonNulls.length, 3);
    ledger.clear();
    ledger.arrive(77, outgoing: false);
    expect(ledger.take(77), isNotNull);
  });
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      '$platform typed sends and transient cues settle with no idle ticker',
      (tester) async {
        for (final mode in GlassPerformanceMode.values) {
          var completed = 0;
          final key = UniqueKey();
          await tester.pumpWidget(
            host(
              Stack(
                key: key,
                children: [
                  for (final shape in SendShape.values)
                    MotionCue(
                      initial: true,
                      kind: MotionKind.send,
                      shape: shape,
                      origin: const Offset(270, 400),
                      child: const SizedBox(width: 100, height: 60),
                    ),
                  const TypingCue(),
                  const Positioned.fill(child: JumpHighlight()),
                  Positioned.fill(
                    child: ReactionFlight(
                      start: const Offset(20, 5),
                      end: const Offset(50, 40),
                      emoji: '👍',
                      onEnd: () => completed++,
                    ),
                  ),
                ],
              ),
              platform: platform,
              mode: mode,
            ),
          );
          await tester.pump(const Duration(milliseconds: 55));
          expect(tester.takeException(), isNull);
          await tester.pumpAndSettle();
          expect(completed, 1);
          expect(tester.binding.transientCallbackCount, 0);
        }
      },
    );
    testWidgets(
      '$platform applies all three preferences, memory and accessibility',
      (tester) async {
        late MotionLevel current;
        final probe = Builder(
          builder: (context) {
            current = MotionLevel.of(context);
            return const SizedBox();
          },
        );
        for (final mode in GlassPerformanceMode.values) {
          await tester.pumpWidget(host(probe, platform: platform, mode: mode));
          expect(current, switch (mode) {
            GlassPerformanceMode.auto => MotionLevel.normal,
            GlassPerformanceMode.effects => MotionLevel.rich,
            GlassPerformanceMode.powerSave => MotionLevel.light,
          });
          await tester.pumpWidget(
            host(probe, platform: platform, mode: mode, reduced: true),
          );
          expect(current, MotionLevel.off);
        }
        await tester.pumpWidget(
          host(
            probe,
            platform: platform,
            mode: GlassPerformanceMode.auto,
            tier: GlassPerformanceTier.premium,
          ),
        );
        expect(current, MotionLevel.rich);
        await tester.pumpWidget(
          host(
            probe,
            platform: platform,
            mode: GlassPerformanceMode.auto,
            tier: GlassPerformanceTier.premium,
            limited: true,
          ),
        );
        expect(current, MotionLevel.light);
        await tester.pumpWidget(host(probe, platform: platform, active: false));
        expect(current, MotionLevel.off);
      },
    );
  }
  testWidgets(
    'all transitions settle, interrupt and release tickers without rebuilding content',
    (tester) async {
      var builds = 0;
      final content = Builder(
        builder: (_) {
          builds++;
          return const SizedBox(width: 90, height: 40);
        },
      );
      for (final kind in MotionKind.values) {
        Widget cue(int event) => MotionCue(
          key: ValueKey(kind),
          event: event,
          initial: true,
          kind: kind,
          distance: 60,
          origin: const Offset(22, 400),
          child: content,
        );
        await tester.pumpWidget(host(cue(1)));
        final first = builds;
        await tester.pump(const Duration(milliseconds: 40));
        await tester.pumpWidget(host(cue(2)));
        await tester.pump(const Duration(milliseconds: 45));
        await tester.pumpWidget(host(cue(3)));
        await tester.pumpAndSettle();
        expect(builds, first);
        expect(tester.binding.transientCallbackCount, 0);
        expect(
          tester.getCenter(find.byWidget(content)),
          const Offset(400, 300),
        );
        await tester.pumpWidget(host(cue(4)));
        await tester.pumpWidget(host(cue(4), active: false));
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(host(cue(4)));
        expect(tester.binding.transientCallbackCount, 0);
      }
    },
  );
  testWidgets('moving row begins at its old slot and can be interrupted', (
    tester,
  ) async {
    Widget row(int index) => MotionCue(
      kind: MotionKind.move,
      event: index,
      distance: 60,
      child: const Text('row'),
    );
    await tester.pumpWidget(host(row(3)));
    await tester.pumpWidget(host(row(1)));
    expect(tester.getCenter(find.text('row')).dy, closeTo(420, 1));
    await tester.pump(const Duration(milliseconds: 45));
    await tester.pumpWidget(host(row(0), reduced: true));
    expect(tester.getCenter(find.text('row')).dy, closeTo(300, 1));
    await tester.pumpAndSettle();
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'thumbnail transition preserves live viewer during policy changes on $platform',
      (tester) async {
        final nav = GlobalKey<NavigatorState>();
        final mode = ValueNotifier(GlassPerformanceMode.effects);
        addTearDown(mode.dispose);
        await tester.pumpWidget(
          ValueListenableBuilder(
            valueListenable: mode,
            builder: (_, value, child) => GlassPerformanceScope(
              quality: glass.GlassQuality.standard,
              frostEnabled: false,
              mode: value,
              child: child!,
            ),
            child: MaterialApp(
              navigatorKey: nav,
              theme: ThemeData(
                platform: platform,
                pageTransitionsTheme: const PageTransitionsTheme(
                  builders: {
                    TargetPlatform.android: NavoSlidePageTransitionsBuilder(),
                    TargetPlatform.iOS: NavoCupertinoPageTransitionsBuilder(),
                  },
                ),
              ),
              home: const Text('chat'),
            ),
          ),
        );
        nav.currentState!.push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            settings: const RouteSettings(
              arguments: {'navo.media.source': Rect.fromLTWH(30, 50, 100, 100)},
            ),
            builder: (_) => const Scaffold(body: Text('viewer')),
          ),
        );
        await tester.pump();
        await tester.pump();
        final viewer = find.byType(Scaffold);
        final state = tester.state(viewer);
        expect(tester.getCenter(viewer).dx, closeTo(80, 1));
        await tester.pumpAndSettle();
        expect(tester.getCenter(viewer).dx, closeTo(400, 1));
        mode.value = GlassPerformanceMode.powerSave;
        await tester.pumpAndSettle();
        expect(tester.state(viewer), same(state));
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('chat'), findsOneWidget);
      },
    );
  }
}
