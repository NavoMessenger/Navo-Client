//
//  statistics_chart_test.dart
//
//  Guards the statistics time-window range selector ("时段选择"): the dual
//  handle timeline must track the pointer (snapped to data columns), never
//  let the handles cross, and support whole-window moves from the selected
//  region.
//

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/statistics_chart.dart';

const _trackKey = ValueKey('statsRangeTrack');

/// Six daily data points (Jan 1..6 1970) so every column has a distinct date.
StatsGraphData _graph() {
  final json = jsonEncode({
    'columns': [
      ['x', 0, 86400000, 172800000, 259200000, 345600000, 432000000],
      ['views', 1, 3, 2, 5, 4, 6],
    ],
    'types': {'views': 'line'},
    'names': {'views': 'views'},
  });
  return StatsGraphData.tryParse(json)!;
}

Widget _harness(StatsGraphData data) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 500, child: StatisticsChart(data: data)),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'middle range uses its own values and timestamps for click and keyboard zoom',
    (tester) async {
      final data = _graph()..zoomToken = 'zoom';
      final requests = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 500,
                child: StatisticsChart(
                  data: data,
                  zoomLoader: (token, x) async {
                    requests.add(x);
                    return null;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final rect = tester.getRect(find.byKey(_trackKey));
      await tester.dragFrom(
        Offset(rect.left + 5, rect.center.dy),
        Offset(rect.width * .35, 0),
      );
      await tester.pump();
      await tester.dragFrom(
        Offset(rect.right - 5, rect.center.dy),
        Offset(-rect.width * .4, 0),
      );
      await tester.pump();
      expect(find.text('Jan 3 — Jan 4'), findsOneWidget);
      final plot = find.byKey(const ValueKey('statsPlot'));
      await tester.tapAt(tester.getRect(plot).centerLeft + const Offset(5, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('views: 2'), findsOneWidget);
      expect(requests, [172800000]);
      Focus.of(tester.element(plot)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.textContaining('views: 5'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(requests, [172800000, 259200000]);
    },
  );

  testWidgets('default selection covers the full loaded range', (tester) async {
    await tester.pumpWidget(_harness(_graph()));
    await tester.pump();

    expect(find.text('Jan 1 — Jan 6'), findsOneWidget);
  });

  testWidgets('start handle drags with the pointer and snaps to a column', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(_graph()));
    await tester.pump();
    final rect = tester.getRect(find.byKey(_trackKey));

    // Grab the start handle (near the left edge) and drag to ~35% of the
    // track. 0.35 * 5 columns ≈ 1.8 → snaps to column 2.
    await tester.dragFrom(
      Offset(rect.left + 5, rect.center.dy),
      Offset(rect.width * 0.35, 0),
    );
    await tester.pump();

    expect(find.text('Jan 3 — Jan 6'), findsOneWidget);
  });

  testWidgets('end handle clamps at the start handle (no crossing)', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(_graph()));
    await tester.pump();
    final rect = tester.getRect(find.byKey(_trackKey));

    // Narrow the selection first: start → column 2, end → column 3.
    await tester.dragFrom(
      Offset(rect.left + 5, rect.center.dy),
      Offset(rect.width * 0.35, 0),
    );
    await tester.dragFrom(
      Offset(rect.right - 5, rect.center.dy),
      Offset(-rect.width * 0.6, 0),
    );
    await tester.pump();
    expect(find.text('Jan 3 — Jan 4'), findsOneWidget);

    // Drag the start handle far past the end handle: it must stay at end - 1.
    await tester.dragFrom(
      Offset(rect.left + 5, rect.center.dy),
      Offset(rect.width * 0.9, 0),
    );
    await tester.pump();
    expect(find.text('Jan 3 — Jan 4'), findsOneWidget);
  });

  testWidgets('dragging the selected region moves the whole window', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(_graph()));
    await tester.pump();
    final rect = tester.getRect(find.byKey(_trackKey));

    // Narrow to [2, 3].
    await tester.dragFrom(
      Offset(rect.left + 5, rect.center.dy),
      Offset(rect.width * 0.35, 0),
    );
    await tester.dragFrom(
      Offset(rect.right - 5, rect.center.dy),
      Offset(-rect.width * 0.6, 0),
    );
    await tester.pump();
    expect(find.text('Jan 3 — Jan 4'), findsOneWidget);

    // Grab the middle of the selection and drag right by ~2 columns.
    final midX = rect.left + rect.width * (2.5 / 5);
    await tester.dragFrom(
      Offset(midX, rect.center.dy),
      Offset(rect.width * 0.4, 0),
    );
    await tester.pump();
    expect(find.text('Jan 5 — Jan 6'), findsOneWidget);

    // At the right edge the window stops; dragging further changes nothing.
    await tester.dragFrom(
      Offset(midX, rect.center.dy),
      Offset(rect.width * 0.9, 0),
    );
    await tester.pump();
    expect(find.text('Jan 5 — Jan 6'), findsOneWidget);
  });
}
