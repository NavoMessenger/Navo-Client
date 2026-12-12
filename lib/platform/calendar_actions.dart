//
//  calendar_actions.dart
//
//  Cross-platform add-to-calendar / create-reminder for date entities.
//  iOS/Android use MethodChannel `navo/calendar`; desktop platforms create a
//  temporary .ics file and open it with the user's calendar application. This
//  keeps the macOS feature user initiated without requesting Calendar access.
//

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'open_local_file.dart';

const _channel = MethodChannel('navo/calendar');

class CalendarActions {
  CalendarActions._();

  static Future<bool> wasPermissionDenied({required bool reminders}) async {
    if (kIsWeb || !Platform.isIOS) return false;
    try {
      final state = await _channel.invokeMethod<String>('permissionStatus', {
        'kind': reminders ? 'reminders' : 'calendar',
      });
      return state == 'denied';
    } catch (_) {
      return false;
    }
  }

  static bool get _usesNativeChannel =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Opens the system calendar editor / inserts an event at [when].
  static Future<void> addToCalendar({
    required DateTime when,
    required String title,
    bool includeTime = true,
  }) async {
    if (_usesNativeChannel) {
      await _channel.invokeMethod<void>('addEvent', {
        'title': title,
        'unixTime': when.millisecondsSinceEpoch ~/ 1000,
        'includeTime': includeTime,
      });
      return;
    }
    await _openIcs(
      when: when,
      title: title,
      includeTime: includeTime,
      withAlarm: false,
    );
  }

  /// Creates a reminder (Apple Reminders / Android calendar+alarm / .ics+VALARM).
  static Future<void> createReminder({
    required DateTime when,
    required String title,
    bool includeTime = true,
  }) async {
    if (_usesNativeChannel) {
      await _channel.invokeMethod<void>('addReminder', {
        'title': title,
        'unixTime': when.millisecondsSinceEpoch ~/ 1000,
        'includeTime': includeTime,
      });
      return;
    }
    await _openIcs(
      when: when,
      title: title,
      includeTime: includeTime,
      withAlarm: true,
    );
  }

  static Future<void> _openIcs({
    required DateTime when,
    required String title,
    required bool includeTime,
    required bool withAlarm,
  }) async {
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/navo_date_${when.millisecondsSinceEpoch}.ics';
    final file = File(path);
    await file.writeAsString(
      buildIcs(
        when: when,
        title: title,
        includeTime: includeTime,
        withAlarm: withAlarm,
      ),
      flush: true,
    );
    final result = await openLocalFile(
      path: path,
      fileName: 'event.ics',
      mimeType: 'text/calendar',
    );
    if (!result.isSuccess) {
      throw StateError(result.message ?? 'Failed to open calendar file');
    }
  }

  @visibleForTesting
  static String buildIcs({
    required DateTime when,
    required String title,
    required bool includeTime,
    required bool withAlarm,
  }) {
    final utc = when.toUtc();
    String stamp(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}'
        '${d.month.toString().padLeft(2, '0')}'
        '${d.day.toString().padLeft(2, '0')}'
        'T${d.hour.toString().padLeft(2, '0')}'
        '${d.minute.toString().padLeft(2, '0')}'
        '${d.second.toString().padLeft(2, '0')}Z';
    String day(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}'
        '${d.month.toString().padLeft(2, '0')}'
        '${d.day.toString().padLeft(2, '0')}';
    final uid = 'navo-${when.millisecondsSinceEpoch}@navo.im';
    final safeTitle = title
        .replaceAll('\\', '\\\\')
        .replaceAll(';', '\\;')
        .replaceAll(',', '\\,')
        .replaceAll('\n', '\\n');
    final start = includeTime
        ? 'DTSTART:${stamp(utc)}'
        : 'DTSTART;VALUE=DATE:${day(when)}';
    final endLine = includeTime
        ? 'DTEND:${stamp(utc.add(const Duration(hours: 1)))}'
        : 'DTEND;VALUE=DATE:${day(DateTime(when.year, when.month, when.day + 1))}';
    final alarm = withAlarm
        ? '''
BEGIN:VALARM
TRIGGER:-PT0M
ACTION:DISPLAY
DESCRIPTION:$safeTitle
END:VALARM'''
        : '';
    return '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Navo//Date Entity//EN
CALSCALE:GREGORIAN
METHOD:PUBLISH
BEGIN:VEVENT
UID:$uid
DTSTAMP:${stamp(DateTime.now().toUtc())}
$start
$endLine
SUMMARY:$safeTitle$alarm
END:VEVENT
END:VCALENDAR
''';
  }
}
