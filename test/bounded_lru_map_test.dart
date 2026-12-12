import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/bounded_lru_map.dart';

void main() {
  test('read promotes an entry before capacity eviction', () {
    final cache = BoundedLruMap<int, String>(maximumSize: 3);
    cache[1] = 'one';
    cache[2] = 'two';
    cache[3] = 'three';

    expect(cache[1], 'one');
    cache[4] = 'four';

    expect(cache[2], isNull);
    expect(cache[1], 'one');
    expect(cache[3], 'three');
    expect(cache[4], 'four');
  });

  test('trim and account-style removal evict the oldest matching values', () {
    final evicted = <String>[];
    final cache = BoundedLruMap<(int, int), String>(
      maximumSize: 5,
      onEvicted: (_, value) => evicted.add(value),
    );
    cache[(0, 1)] = 'a';
    cache[(1, 1)] = 'b';
    cache[(0, 2)] = 'c';
    cache[(1, 2)] = 'd';

    cache.removeWhere((key, _) => key.$1 == 0);
    expect(cache.length, 2);
    expect(evicted, containsAll(<String>['a', 'c']));

    cache.trimTo(1);
    expect(cache.length, 1);
    expect(cache[(1, 1)], isNull);
    expect(cache[(1, 2)], 'd');
  });

  test('resizing and clearing stay bounded and notify resource owners', () {
    var evictions = 0;
    final cache = BoundedLruMap<int, Object>(
      maximumSize: 4,
      onEvicted: (_, _) => evictions += 1,
    );
    for (var i = 0; i < 4; i++) {
      cache[i] = Object();
    }

    cache.resize(2);
    expect(cache.length, 2);
    expect(evictions, 2);

    cache.clear();
    expect(cache.isEmpty, isTrue);
    expect(evictions, 4);
  });
}
