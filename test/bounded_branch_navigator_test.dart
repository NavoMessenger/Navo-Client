import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navo/app/bounded_branch_navigator.dart';
import 'package:navo/app/navo_router.dart';

void main() {
  testWidgets('cold roots are evicted while an unsaved nested form survives', (
    tester,
  ) async {
    late StatefulNavigationShell shell;
    final router = GoRouter(
      initialLocation: '/b0',
      routes: [
        StatefulShellRoute(
          navigatorContainerBuilder:
              AppShellRouteData.$navigatorContainerBuilder,
          builder: (_, _, navigationShell) {
            shell = navigationShell;
            return navigationShell;
          },
          branches: [
            for (var i = 0; i < 5; i++)
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/b$i',
                    builder: (_, _) => const SizedBox.expand(),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        builder: (_, _) => const Scaffold(body: TextField()),
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final edit = router.push<void>('/b0/edit');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'unsaved draft');
    for (var i = 1; i < 5; i++) {
      shell.goBranch(i);
      await tester.pumpAndSettle();
    }
    expect(
      BoundedBranchNavigator.mountedBranches,
      4,
    ); // Three roots + protected form.
    expect(BoundedBranchNavigator.protectedBranchCount, 1);
    shell.goBranch(0);
    await tester.pumpAndSettle();
    expect(find.text('unsaved draft'), findsOneWidget);
    expect(shell.route.branches[0].navigatorKey.currentState!.canPop(), isTrue);
    router.pop();
    await tester.pumpAndSettle();
    await edit;
    for (var i = 1; i < 5; i++) {
      shell.goBranch(i);
      await tester.pumpAndSettle();
    }
    expect(BoundedBranchNavigator.mountedBranches, 3);
    expect(BoundedBranchNavigator.protectedBranchCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    expect(BoundedBranchNavigator.mountedBranches, 0);
  });
}
