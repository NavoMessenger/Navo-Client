//
//  schedule_models.dart
//
//  Official TDLib one-shot schedule plan (sendAtDate / whenOnline).
//

class SchedulePlan {
  const SchedulePlan({
    this.sendAt,
    this.whenOnline = false,
  });

  /// Local wall-clock send time (ignored when [whenOnline]).
  final DateTime? sendAt;
  final bool whenOnline;
}
