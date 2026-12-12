import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_id_projection.dart';

void main() {
  test('reorder and removal reuse metadata; only unknown IDs are missing', () {
    final projection = TdIdProjection<int>()
      ..seed([1, 2, 3], (id) => id)
      ..setOrder([3, 1]);
    expect(projection.items, [3, 1]);
    expect(projection.missingIds, isEmpty);
    projection.setOrder([4, 3, 1]);
    expect(projection.items, [3, 1]);
    expect(projection.missingIds, {4});
    projection.seed([4, 2], (id) => id);
    expect(projection.items, [4, 3, 1]);
  });
  test('empty is known and late metadata never restores deleted IDs', () {
    final projection = TdIdProjection<int>()
      ..seed([1, 2], (id) => id)
      ..setOrder([2, 1]);
    projection.setOrder([]);
    projection.seed([1, 2], (id) => id);
    expect(projection.hasOrder, isTrue);
    expect(projection.items, isEmpty);
    expect(projection.missingIds, isEmpty);
    projection.clear();
    expect(projection.hasOrder, isFalse);
  });
  test(
    'late metadata fills holes but does not overwrite a newer full update',
    () {
      final projection = TdIdProjection<(int, String)>()..setOrder([1]);
      projection.seed([(1, 'new')], (item) => item.$1, replace: true);
      projection.seed([(1, 'old')], (item) => item.$1);
      expect(projection.items, [(1, 'new')]);
    },
  );
}
