import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/chat_order_projection.dart';

typedef Row = ({int id, int rank, String text});

void main() {
  int compare(Row a, Row b) {
    final order = b.rank.compareTo(a.rank);
    return order != 0 ? order : a.id.compareTo(b.id);
  }

  test('content-only updates use current rows with linear comparison cost', () {
    final previous = <Row>[
      for (var i = 0; i < 2000; i++) (id: i, rank: 2000 - i, text: 'old'),
    ];
    final candidates = <Row>[
      for (final row in previous.reversed)
        (id: row.id, rank: row.rank, text: 'new'),
    ];
    var comparisons = 0;
    final projected = projectChatOrder(
      previous: previous,
      candidates: candidates,
      identity: (row) => row.id,
      compare: (a, b) {
        comparisons++;
        return compare(a, b);
      },
    );
    expect(projected.map((row) => row.id), previous.map((row) => row.id));
    expect(projected.every((row) => row.text == 'new'), isTrue);
    expect(comparisons, 1999);
  });

  test('rank, membership and pin-like changes match a full sort', () {
    final random = Random(731);
    var previous = <Row>[];
    for (var iteration = 0; iteration < 200; iteration++) {
      final candidates = <Row>[
        for (var i = 0; i < 80; i++)
          if (random.nextBool())
            (id: i, rank: random.nextInt(10), text: '$iteration'),
      ]..shuffle(random);
      final expected = candidates.toList()..sort(compare);
      final actual = projectChatOrder(
        previous: previous,
        candidates: candidates,
        identity: (row) => row.id,
        compare: compare,
      );
      expect(actual, expected);
      previous = actual;
    }
    expect(
      projectChatOrder<Row, int>(
        previous: previous,
        candidates: [],
        identity: (row) => row.id,
        compare: compare,
      ),
      isEmpty,
    );
  });
}
