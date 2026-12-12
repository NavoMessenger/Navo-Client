import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_format_menu.dart';
import 'package:navo/platform/calendar_actions.dart';

void main() {
  test('date picker limit stays inside TDLib signed int32 unix time', () {
    final lastDay = latestTdDateTimeFullLocalDay();
    final endOfDay = DateTime(
      lastDay.year,
      lastDay.month,
      lastDay.day,
      23,
      59,
      59,
    );

    expect(
      endOfDay.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond,
      lessThanOrEqualTo(tdDateTimeUnixMax),
    );
  });

  test('date-only ICS preserves local calendar date', () {
    final when = DateTime(2026, 10);
    final ics = CalendarActions.buildIcs(
      when: when,
      title: 'Local date',
      includeTime: false,
      withAlarm: false,
    );

    expect(ics, contains('DTSTART;VALUE=DATE:20261001'));
    expect(ics, contains('DTEND;VALUE=DATE:20261002'));
  });

  test('reminder ICS contains an immediate display alarm', () {
    final ics = CalendarActions.buildIcs(
      when: DateTime(2026, 10, 1, 9, 30),
      title: 'Meeting, room 1',
      includeTime: true,
      withAlarm: true,
    );

    expect(ics, contains('BEGIN:VALARM'));
    expect(ics, contains('TRIGGER:-PT0M'));
    expect(ics, contains(r'SUMMARY:Meeting\, room 1'));
  });
}
