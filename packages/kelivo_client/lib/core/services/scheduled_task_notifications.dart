import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../../navo/access.dart';
import 'package:flutter/services.dart';

import '../models/scheduled_task.dart';
import '../models/scheduled_task_payload.dart';

abstract class ScheduledTaskNotifications {
  Future<bool> schedule(
    ScheduledTask task,
    ScheduledTaskRun run,
    ScheduledTaskPayload? payload,
  );
  Future<void> cancel(String runId);
  Future<Set<String>> pending();
  Future<bool> requestPermission();
  Future<void> beginPreparation();
  Future<void> endPreparation();
}

/// The OS only displays a generic notification. iOS also grants finite preparation time.
class IosScheduledTaskNotifications implements ScheduledTaskNotifications {
  IosScheduledTaskNotifications({
    required this.reminderBody,
    required this.resultBody,
    MethodChannel? channel,
  }) : _channel =
           channel ?? const MethodChannel('app.scheduled_notifications') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'expired') await onExpiration?.call();
    });
  }
  Future<void> Function()? onExpiration;
  final _owner = ClientAccess.active;
  String get _prefix => '${_owner?.namespace}.';
  bool hideContent = true;
  final MethodChannel _channel;
  final String Function() reminderBody, resultBody;

  @override
  Future<bool> schedule(
    ScheduledTask task,
    ScheduledTaskRun run,
    ScheduledTaskPayload? payload,
  ) async {
    _owner?.check();
    if (!task.notify ||
        payload == null &&
            task.unavailablePolicy == ScheduledTaskUnavailablePolicy.skip) {
      await cancel(run.id);
      return false;
    }
    return await _channel.invokeMethod<bool>('schedule', {
          'runId': '$_prefix${run.id}',
          'at': run.scheduledFor!.millisecondsSinceEpoch,
          'title': 'Navo AI',
          'prepared': payload != null,
          'body': payload == null ? reminderBody() : resultBody(),
          'payload': 'navo-ai-task:$_prefix${run.id}',
        }) ??
        false;
  }

  @override
  Future<void> cancel(String runId) =>
      _channel.invokeMethod<void>('cancel', '$_prefix$runId');
  @override
  Future<Set<String>> pending() async =>
      (await _channel.invokeListMethod<String>('pending') ?? [])
          .where((id) => id.startsWith(_prefix))
          .map((id) => id.substring(_prefix.length))
          .toSet();
  @override
  Future<bool> requestPermission() async {
    if (Platform.isAndroid) {
      await FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    }
    return await _channel.invokeMethod<bool>('permission') ?? false;
  }
  @override
  Future<void> beginPreparation() =>
      _channel.invokeMethod<void>('beginPreparation');
  @override
  Future<void> endPreparation() =>
      _channel.invokeMethod<void>('endPreparation');
}
