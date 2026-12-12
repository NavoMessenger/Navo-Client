import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/page_transitions.dart';
import 'package:navo/app/route_work_scope.dart';
import 'package:navo/app/transition_coordinator.dart';

class _PageProbe extends StatefulWidget {
  const _PageProbe({super.key});
  @override
  State<_PageProbe> createState() => _PageProbeState();
}

class _PageProbeState extends State<_PageProbe> {
  int builds = 0;
  @override
  Widget build(BuildContext context) {
    builds++;
    return const Scaffold(body: Center(child: Text('destination')));
  }
}

void main() {
  testWidgets(
    'offscreen preview waits for motion and is cancelled when replaced by active content',
    (tester) async {
      var builds = 0;
      final token = TransitionCoordinator.shared.begin(TransitionKind.page);
      Widget preview() => AfterRouteTransition(
        builder: (_) {
          builds++;
          return const Text('decoded preview');
        },
        placeholder: const Text('mini preview'),
      );
      await tester.pumpWidget(
        Directionality(textDirection: TextDirection.ltr, child: preview()),
      );
      expect(builds, 0);
      expect(find.text('mini preview'), findsOneWidget);
      // Becoming active bypasses the offscreen wrapper immediately.
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Text('active image'),
        ),
      );
      expect(find.text('active image'), findsOneWidget);
      TransitionCoordinator.shared.end(token);
      await tester.pumpAndSettle();
      expect(builds, 0);
      final second = TransitionCoordinator.shared.begin(TransitionKind.page);
      await tester.pumpWidget(
        Directionality(textDirection: TextDirection.ltr, child: preview()),
      );
      expect(builds, 0);
      TransitionCoordinator.shared.end(second);
      await tester.pumpAndSettle();
      expect(builds, 1);
      expect(find.text('decoded preview'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('mobile navigation has timed push and pop transitions', () {
    for (final builder in <PageTransitionsBuilder>[
      const NavoSlidePageTransitionsBuilder(),
      const NavoCupertinoPageTransitionsBuilder(),
    ]) {
      expect(builder.transitionDuration, const Duration(milliseconds: 260));
      expect(
        builder.reverseTransitionDuration,
        const Duration(milliseconds: 220),
      );
    }
  });
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final reduced in [false, true]) {
      testWidgets(
        '$platform fullscreen transition respects reduced motion=$reduced',
        (tester) async {
          final navigator = GlobalKey<NavigatorState>();
          const destination = Key('fullscreen-destination');
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: navigator,
              theme: ThemeData(
                platform: platform,
                pageTransitionsTheme: const PageTransitionsTheme(
                  builders: {
                    TargetPlatform.iOS: NavoCupertinoPageTransitionsBuilder(),
                    TargetPlatform.android: NavoSlidePageTransitionsBuilder(),
                  },
                ),
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduced),
                child: child!,
              ),
              home: const Scaffold(body: Text('root')),
            ),
          );
          unawaited(
            navigator.currentState!.push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) =>
                    const Scaffold(key: destination, body: Text('dialog')),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          final intermediateY = tester.getTopLeft(find.byKey(destination)).dy;
          if (reduced) {
            expect(intermediateY, 0);
          } else {
            expect(intermediateY, greaterThan(0));
            expect(intermediateY, lessThan(tester.view.physicalSize.height));
          }
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(find.byKey(destination)).dy, 0);
          navigator.currentState!.pop();
          await tester.pumpAndSettle();
          expect(find.text('root'), findsOneWidget);
        },
      );
    }
    testWidgets(
      '$platform keeps the mounted page and state across every animation frame',
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        final page = GlobalKey<_PageProbeState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            navigatorObservers: [MotionNavigatorObserver()],
            theme: ThemeData(
              platform: platform,
              pageTransitionsTheme: const PageTransitionsTheme(
                builders: {
                  TargetPlatform.iOS: NavoCupertinoPageTransitionsBuilder(),
                  TargetPlatform.android: NavoSlidePageTransitionsBuilder(),
                },
              ),
            ),
            home: const Scaffold(body: Text('root')),
          ),
        );
        await tester.pumpAndSettle();
        unawaited(
          navigator.currentState!.push(
            MaterialPageRoute<void>(builder: (_) => _PageProbe(key: page)),
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('destination'), findsOneWidget);
        final startingX = tester.getTopLeft(find.text('destination')).dx;
        await tester.pump(const Duration(milliseconds: 100));
        final movingX = tester.getTopLeft(find.text('destination')).dx;
        expect(movingX, lessThan(startingX));
        final state = page.currentState!;
        final owner = RouteWorkScope.read(state.context)!;
        for (var i = 0; i < 18; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(page.currentState, same(state));
        }
        await tester.pumpAndSettle();
        expect(state.builds, lessThan(5));
        expect(
          movingX,
          greaterThan(tester.getTopLeft(find.text('destination')).dx),
        );
        expect(owner.isCurrent, isTrue);
        if (platform == TargetPlatform.iOS) {
          final cancel = await tester.startGesture(const Offset(1, 300));
          await cancel.moveBy(const Offset(100, 0));
          await tester.pump();
          expect(navigator.currentState!.userGestureInProgress, isTrue);
          expect(
            tester.getTopLeft(find.text('destination')).dx,
            greaterThan(400),
          );
          await tester.pump(const Duration(milliseconds: 200));
          await cancel.up();
          await tester.pumpAndSettle();
          expect(page.currentState, same(state));
          expect(TransitionCoordinator.shared.profile.isAnimating, isFalse);
          final back = await tester.startGesture(const Offset(1, 300));
          await back.moveBy(const Offset(650, 0));
          await tester.pump(const Duration(milliseconds: 200));
          await back.up();
        } else {
          final settledX = tester.getTopLeft(find.text('destination')).dx;
          navigator.currentState!.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(page.currentState, same(state));
          expect(
            tester.getTopLeft(find.text('destination')).dx,
            greaterThan(settledX),
          );
        }
        await tester.pumpAndSettle();
        expect(page.currentState, isNull);
        expect(owner.isCurrent, isFalse);
        expect(find.text('root'), findsOneWidget);
        expect(TransitionCoordinator.shared.profile.isAnimating, isFalse);
      },
    );
  }
}
