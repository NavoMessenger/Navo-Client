// Architecture regression probes, updated from the original audit fixtures.
// Run: flutter test --no-pub tool/memory_architecture_probe_test.dart
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navo/app/memory_budget_controller.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('entity compaction releases full payloads but preserves sync state', () {
    final state = ChatStateStore.shared;
    final entities = TelegramEntityStore.shared;
    const slot = 123456;
    addTearDown(() {
      state.clearSlot(slot);
      entities.clearSlot(slot);
    });
    for (var id = 1; id <= 9000; id++) {
      state.seedChat({
        '@type': 'chat',
        'id': id,
        'title': 'synthetic-$id',
        'unread_count': id,
        'last_message': {
          'id': id,
          'content': {
            '@type': 'messageText',
            'text': {'text': 'synthetic payload $id'},
          },
        },
      }, accountSlot: slot);
    }
    entities.trimForMemoryPressure();
    var retained = 0;
    for (var id = 1; id <= 9000; id++) {
      if (state.state(id, accountSlot: slot)?.raw['last_message'] != null) {
        retained++;
      }
    }
    expect(entities.entryCount, lessThanOrEqualTo(4096));
    expect(retained, 4096);
    expect(state.state(1, accountSlot: slot)!.unreadCount, 1);
    expect(state.state(1, accountSlot: slot)!.raw['navo_partial'], isTrue);
    expect(state.debugSnapshot['signals'], 0);
    expect(state.debugSnapshot['retainedPayloads'], 0);
    // ignore: avoid_print
    print(
      'PROBE entity_entries=${entities.entryCount} shared_full_chats=$retained',
    );
  });

  test('dense visible animations share the actual frame byte budget', () {
    final governor = AnimationResourceGovernor.shared;
    governor.setLifecycle(
      foreground: true,
      compact: false,
      severePressure: false,
    );
    final size = governor.frameSizeFor(720, visibleSources: 100);
    expect(
      100 * size * size * 4,
      lessThanOrEqualTo(governor.textureBudgetBytes ~/ 2),
    );
    expect(governor.frameSizeFor(96, visibleSources: 4), 96);
    expect(governor.frameRateFor(0), 30);
    expect(governor.frameRateFor(1), 30);
    // ignore: avoid_print
    print(
      'PROBE texture_budget=${governor.textureBudgetBytes} '
      'dense_frame_size=$size center_fps=30 edge_fps=30',
    );
  });

  testWidgets('production shell bounds roots and remounts evicted branches', (
    tester,
  ) async {
    final mounted = <int>{};
    late StatefulNavigationShell shell;
    final router = GoRouter(
      initialLocation: '/branch/0',
      routes: [
        StatefulShellRoute(
          navigatorContainerBuilder:
              AppShellRouteData.$navigatorContainerBuilder,
          builder: (_, _, navigationShell) {
            shell = navigationShell;
            return navigationShell;
          },
          branches: [
            for (var i = 0; i < 9; i++)
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/branch/$i',
                    builder: (_, _) => _BranchProbe(id: i, mountedIds: mounted),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      WidgetsApp.router(color: const Color(0xFFFFFFFF), routerConfig: router),
    );
    await tester.pumpAndSettle();
    for (var i = 1; i < 9; i++) {
      shell.goBranch(i);
      await tester.pumpAndSettle();
    }
    expect(mounted.length, MemoryBudgetController.maxRetainedTabs);
    expect(mounted, isNot(contains(0)));
    shell.goBranch(0);
    await tester.pumpAndSettle();
    expect(mounted, contains(0));
    expect(mounted.length, MemoryBudgetController.maxRetainedTabs);
    // ignore: avoid_print
    print(
      'PROBE shell_mounted_branches=${mounted.length} declared_tab_limit='
      '${MemoryBudgetController.maxRetainedTabs}',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    expect(mounted, isEmpty);
  });
}

class _BranchProbe extends StatefulWidget {
  const _BranchProbe({required this.id, required this.mountedIds});
  final int id;
  final Set<int> mountedIds;
  @override
  State<_BranchProbe> createState() => _BranchProbeState();
}

class _BranchProbeState extends State<_BranchProbe> {
  @override
  void initState() {
    super.initState();
    widget.mountedIds.add(widget.id);
  }

  @override
  void dispose() {
    widget.mountedIds.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
