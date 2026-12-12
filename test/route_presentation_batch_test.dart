import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/route_presentation_batch.dart';
import 'package:navo/app/route_work_owner.dart';
import 'package:navo/app/transition_coordinator.dart';
import 'package:navo/app/transition_idle_work.dart';
import 'package:navo/profile/profile_detail_controller.dart';

void main() {
  testWidgets(
    'primary data commits during motion; supplementary results commit once after motion',
    (tester) async {
      final owner = RouteWorkOwner();
      final scheduler = TransitionIdleWork();
      var commits = 0;
      final values = <int>[];
      final batch = RoutePresentationBatch(
        owner: owner,
        scheduler: scheduler,
        commit: (action) {
          commits++;
          action();
        },
      );
      addTearDown(() {
        batch.dispose();
        owner.dispose();
        scheduler.dispose();
      });
      final token = TransitionCoordinator.shared.begin(TransitionKind.page);
      batch.add('user', () => values.add(1), supplementary: false);
      batch.add('photos', () => values.add(2));
      batch.add('photos', () => values.add(3));
      batch.add('gifts', () => values.add(4));
      await tester.pump();
      expect(values, [1]);
      expect(commits, 1);
      TransitionCoordinator.shared.end(token);
      await tester.pump();
      expect(values, [1, 3, 4]);
      expect(commits, 2);
    },
  );
  testWidgets(
    'account epoch changes and disposal reject pending presentation',
    (tester) async {
      var active = true;
      final owner = RouteWorkOwner(currentCheck: () => active);
      var commits = 0;
      final batch = RoutePresentationBatch(
        owner: owner,
        commit: (action) {
          commits++;
          action();
        },
      );
      batch.add('primary', () {}, supplementary: false);
      batch.add('supplement', () {});
      owner.invalidate();
      await tester.pump();
      expect(commits, 0);
      batch.add('primary', () {}, supplementary: false);
      active = false;
      await tester.pump();
      expect(commits, 0);
      active = true;
      batch.add('primary', () {}, supplementary: false);
      batch.dispose();
      owner.dispose();
      await tester.pump();
      expect(commits, 0);
    },
  );
  test('controller batch emits once for multiple field updates', () {
    final controller = ProfileDetailController();
    var notices = 0;
    controller.addListener(() => notices++);
    controller.batch(() {
      controller.update((it) => it.name = 'profile');
      controller.batch(() => controller.update((it) => it.loading = false));
    });
    expect(notices, 1);
    expect(controller.name, 'profile');
    expect(controller.loading, isFalse);
    controller.dispose();
  });
}
