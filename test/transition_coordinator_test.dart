import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/transition_coordinator.dart';

void main() {
  test('motion tokens expose and clear the active transition kind', () {
    final coordinator = TransitionCoordinator.shared;
    final token = coordinator.begin(TransitionKind.tab);

    expect(coordinator.profile.isAnimating, isTrue);
    expect(coordinator.profile.activeKinds, contains(TransitionKind.tab));

    coordinator.end(token);
    expect(coordinator.profile.isAnimating, isFalse);
  });

  test('motion coordination never enters a visual degradation phase', () {
    final coordinator = TransitionCoordinator.shared;
    final token = coordinator.begin(TransitionKind.drawer);

    expect(coordinator.profile.phase, MotionPhase.transitioning);

    coordinator.end(token);
    expect(coordinator.profile.phase, MotionPhase.idle);
  });
  testWidgets(
    'pop and modal motion stay active until their reverse animation completes',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [MotionNavigatorObserver()],
          home: const Scaffold(),
        ),
      );
      await tester.pumpAndSettle();
      final route = MaterialPageRoute<void>(builder: (_) => const Scaffold());
      unawaited(navigator.currentState!.push(route));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        TransitionCoordinator.shared.profile.activeKinds,
        contains(TransitionKind.page),
      );
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pump();
      expect(TransitionCoordinator.shared.profile.isAnimating, true);
      await tester.pumpAndSettle();
      expect(TransitionCoordinator.shared.profile.isAnimating, false);
      unawaited(
        showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const Dialog(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(
        TransitionCoordinator.shared.profile.activeKinds,
        contains(TransitionKind.modal),
      );
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pump();
      expect(TransitionCoordinator.shared.profile.isAnimating, true);
      await tester.pumpAndSettle();
      expect(TransitionCoordinator.shared.profile.isAnimating, false);
    },
  );

  testWidgets('removing a navigator during motion releases its ownership', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [MotionNavigatorObserver()],
        home: const Scaffold(),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(TransitionCoordinator.shared.profile.isAnimating, true);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(TransitionCoordinator.shared.profile.isAnimating, false);
  });

  testWidgets('interactive gesture owns motion until cancellation is settled', (
    tester,
  ) async {
    final observer = MotionNavigatorObserver();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [observer],
        home: const Scaffold(),
      ),
    );
    await tester.pumpAndSettle();
    final route = MaterialPageRoute<void>(builder: (_) => const Scaffold());
    unawaited(navigator.currentState!.push(route));
    await tester.pumpAndSettle();
    observer.didStartUserGesture(route, null);
    expect(TransitionCoordinator.shared.profile.isAnimating, isTrue);
    // Even a controller still at its completed endpoint is owned while dragging.
    await tester.pump();
    expect(TransitionCoordinator.shared.profile.isAnimating, isTrue);
    observer.didStopUserGesture();
    expect(TransitionCoordinator.shared.profile.isAnimating, isFalse);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
  });

  testWidgets('build-phase motion notifications are coalesced safely', (
    tester,
  ) async {
    final coordinator = TransitionCoordinator.shared;
    var notices = 0;
    void listener() => notices++;
    coordinator.addListener(listener);
    addTearDown(() => coordinator.removeListener(listener));
    var once = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (_) {
            if (!once) {
              once = true;
              final token = coordinator.begin(TransitionKind.tab);
              coordinator.end(token);
              expect(notices, 0);
            }
            return const SizedBox();
          },
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(notices, 1);
    expect(coordinator.profile.isAnimating, false);
  });

  testWidgets('non-reactive top route follows modal push and dismissal', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [MotionNavigatorObserver()],
        home: const Scaffold(),
      ),
    );
    await tester.pumpAndSettle();
    final original = MotionNavigatorObserver.topRoute(navigator.currentState!);
    expect(original, isNotNull);
    final modal = DialogRoute<void>(
      context: navigator.currentContext!,
      builder: (_) => const Dialog(child: Text('modal')),
    );
    unawaited(navigator.currentState!.push(modal));
    await tester.pumpAndSettle();
    expect(
      MotionNavigatorObserver.topRoute(navigator.currentState!),
      same(modal),
    );
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(
      MotionNavigatorObserver.topRoute(navigator.currentState!),
      same(original),
    );
  });
}
