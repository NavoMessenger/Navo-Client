import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/statistics_chart.dart';
import 'package:navo/monetization/monetization_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  StatsGraphData graph() {
    final data = StatsGraphData.tryParse('''
    {
      "columns": [
        ["x", 1700000000000, 1700000864000, 1700001728000, 1700002592000, 1700003456000],
        ["views", 1, 2, 3, 4, 5]
      ],
      "types": {"views": "bar"},
      "names": {"views": "views"}
    }
    ''');
    expect(data, isNotNull);
    return data!;
  }

  test('slice keeps points inside the inclusive window', () {
    final sliced = graph().slice(
      DateTime.fromMillisecondsSinceEpoch(1700000000000),
      DateTime.fromMillisecondsSinceEpoch(1700001728000),
    );
    expect(sliced, isNotNull);
    expect(sliced!.x, [1700000000000, 1700000864000, 1700001728000]);
    expect(sliced.columns['views'], [1, 2, 3]);
    expect(sliced.types['views'], 'bar');
    expect(sliced.seriesOrder, ['views']);
    expect(sliced.isEmpty, isFalse);
  });

  test('slice with an empty window returns null', () {
    final sliced = graph().slice(
      DateTime.fromMillisecondsSinceEpoch(1700003456000 + 86400000),
      DateTime.fromMillisecondsSinceEpoch(1700003456000 + 2 * 86400000),
    );
    expect(sliced, isNull);
  });

  test('scaled multiplies series values and keeps x', () {
    final scaled = graph().scaled(1e-9);
    expect(scaled, isNotNull);
    expect(scaled!.x, graph().x);
    final expected = [1e-9, 2e-9, 3e-9, 4e-9, 5e-9];
    final actual = scaled.columns['views']!;
    for (var i = 0; i < expected.length; i++) {
      expect(actual[i], closeTo(expected[i], 1e-18));
    }
    expect(scaled.seriesOrder, ['views']);
  });

  test('startOfWeek anchors at Sunday midnight', () {
    final sun = DateTime(2026, 8, 16); // Sunday
    final mon = DateTime(2026, 8, 17); // Monday
    final wed = DateTime(2026, 8, 19); // Wednesday
    expect(startOfWeek(mon), sun);
    expect(startOfWeek(sun), sun);
    expect(startOfWeek(wed), sun);
    expect(startOfWeek(mon).hour, 0);
    expect(startOfWeek(mon).weekday, DateTime.sunday);
  });
}
