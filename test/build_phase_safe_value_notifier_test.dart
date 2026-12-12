import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/build_phase_safe_value_notifier.dart';

void main() {
  testWidgets('defers and coalesces values written during build', (
    tester,
  ) async {
    final notifier = BuildPhaseSafeValueNotifier<int>(0);
    addTearDown(notifier.dispose);

    await tester.pumpWidget(_BuildMutationHarness(notifier: notifier));
    expect(find.text('value=0'), findsOneWidget);

    final state = tester.state<_BuildMutationHarnessState>(
      find.byType(_BuildMutationHarness),
    );
    state.showMutation();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(notifier.value, 2);
    expect(find.text('value=0'), findsOneWidget);

    await tester.pump();
    expect(find.text('value=2'), findsOneWidget);
  });

  testWidgets('drops a deferred value when its owner is no longer current', (
    tester,
  ) async {
    final notifier = BuildPhaseSafeValueNotifier<int>(0);
    addTearDown(notifier.dispose);
    var isCurrent = true;

    await tester.pumpWidget(
      _BuildMutationHarness(
        notifier: notifier,
        shouldCommit: () => isCurrent,
        onMutationBuilt: () => isCurrent = false,
      ),
    );
    final state = tester.state<_BuildMutationHarnessState>(
      find.byType(_BuildMutationHarness),
    );
    state.showMutation();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(notifier.value, 0);
  });
}

class _BuildMutationHarness extends StatefulWidget {
  const _BuildMutationHarness({
    required this.notifier,
    this.shouldCommit,
    this.onMutationBuilt,
  });

  final BuildPhaseSafeValueNotifier<int> notifier;
  final bool Function()? shouldCommit;
  final VoidCallback? onMutationBuilt;

  @override
  State<_BuildMutationHarness> createState() => _BuildMutationHarnessState();
}

class _BuildMutationHarnessState extends State<_BuildMutationHarness> {
  bool _showMutation = false;

  void showMutation() => setState(() => _showMutation = true);

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: <Widget>[
        ValueListenableBuilder<int>(
          valueListenable: widget.notifier,
          builder: (_, value, _) => Text('value=$value'),
        ),
        if (_showMutation)
          _BuildMutation(
            notifier: widget.notifier,
            shouldCommit: widget.shouldCommit,
            onBuilt: widget.onMutationBuilt,
          ),
      ],
    ),
  );
}

class _BuildMutation extends StatelessWidget {
  const _BuildMutation({
    required this.notifier,
    this.shouldCommit,
    this.onBuilt,
  });

  final BuildPhaseSafeValueNotifier<int> notifier;
  final bool Function()? shouldCommit;
  final VoidCallback? onBuilt;

  @override
  Widget build(BuildContext context) {
    notifier.setValue(1, shouldCommit: shouldCommit);
    notifier.setValue(2, shouldCommit: shouldCommit);
    onBuilt?.call();
    return const SizedBox.shrink();
  }
}
