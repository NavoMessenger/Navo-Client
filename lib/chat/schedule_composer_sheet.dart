//
//  schedule_composer_sheet.dart
//
//  Official-aligned schedule picker: quick offsets, custom time, when-online.
//

import 'package:flutter/cupertino.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../theme/app_theme.dart';
import 'schedule_models.dart';

Future<SchedulePlan?> showScheduleComposerSheet(
  BuildContext context, {
  bool allowWhenOnline = false,
}) {
  return showGlassSheet<SchedulePlan>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => _ScheduleComposerSheet(allowWhenOnline: allowWhenOnline),
  );
}

class _ScheduleComposerSheet extends StatefulWidget {
  const _ScheduleComposerSheet({required this.allowWhenOnline});
  final bool allowWhenOnline;

  @override
  State<_ScheduleComposerSheet> createState() => _ScheduleComposerSheetState();
}

class _ScheduleComposerSheetState extends State<_ScheduleComposerSheet> {
  late DateTime _picked;
  var _whenOnline = false;

  @override
  void initState() {
    super.initState();
    _picked = _clampToMin(
      _minuteFloor(DateTime.now().add(const Duration(minutes: 5))),
    );
  }

  static DateTime _minuteFloor(DateTime d) =>
      DateTime(d.year, d.month, d.day, d.hour, d.minute);

  DateTime get _min =>
      _minuteFloor(DateTime.now()).add(const Duration(minutes: 1));

  DateTime _clampToMin(DateTime value) {
    final min = _min;
    final v = _minuteFloor(value);
    return v.isBefore(min) ? min : v;
  }

  void _applyQuick(DateTime value) {
    setState(() {
      _whenOnline = false;
      _picked = _clampToMin(value);
    });
  }

  DateTime _tonight() {
    final now = DateTime.now();
    var t = DateTime(now.year, now.month, now.day, 21, 0);
    if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
    return t;
  }

  DateTime _tomorrowMorning() {
    final now = DateTime.now();
    return DateTime(
      now.year,
      now.month,
      now.day,
      9,
      0,
    ).add(const Duration(days: 1));
  }

  void _confirm() {
    if (!_whenOnline) {
      _picked = _clampToMin(_picked);
      if (!_picked.isAfter(DateTime.now())) return;
    }
    Navigator.of(context).pop(
      SchedulePlan(
        sendAt: _whenOnline ? null : _picked,
        whenOnline: _whenOnline,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: c.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  AppStrings.t(AppStringKeys.composerSchedulePickTime),
                  style: AppTextStyle.title(
                    c.textPrimary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ),
            ),
            Flexible(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + bottom),
                shrinkWrap: true,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _chip(
                        AppStrings.t(AppStringKeys.composerScheduleIn1Hour),
                        () => _applyQuick(
                          DateTime.now().add(const Duration(hours: 1)),
                        ),
                      ),
                      _chip(
                        AppStrings.t(AppStringKeys.composerScheduleTonight),
                        () => _applyQuick(_tonight()),
                      ),
                      _chip(
                        AppStrings.t(
                          AppStringKeys.composerScheduleTomorrowMorning,
                        ),
                        () => _applyQuick(_tomorrowMorning()),
                      ),
                    ],
                  ),
                  if (widget.allowWhenOnline) ...[
                    const SizedBox(height: 12),
                    NavoGlassSwitchTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        AppStrings.t(AppStringKeys.composerScheduleWhenOnline),
                        style: AppTextStyle.body(c.textPrimary),
                      ),
                      value: _whenOnline,
                      activeColor: AppTheme.brand,
                      onChanged: (v) => setState(() => _whenOnline = v),
                    ),
                  ],
                  if (!_whenOnline) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 180,
                      child: Builder(
                        builder: (context) {
                          final min = _min;
                          final initial = _clampToMin(_picked);
                          return CupertinoTheme(
                            data: CupertinoThemeData(
                              brightness: Theme.of(context).brightness,
                            ),
                            child: CupertinoDatePicker(
                              key: ValueKey(
                                'sched_${min.millisecondsSinceEpoch}_'
                                '${initial.millisecondsSinceEpoch}',
                              ),
                              initialDateTime: initial,
                              minimumDate: min,
                              use24hFormat: true,
                              onDateTimeChanged: (value) {
                                _picked = _clampToMin(value);
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: NavoGlassButton(
                      prominent: true,
                      onPressed: _confirm,
                      child: Text(
                        AppStrings.t(AppStringKeys.composerScheduleConfirm),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, VoidCallback onTap, {bool selected = false}) {
    final c = context.colors;
    return Material(
      color: selected
          ? AppTheme.brand.withValues(alpha: 0.18)
          : surfaceFill(context),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: AppTextStyle.footnote(
              selected ? AppTheme.brand : c.textPrimary,
              weight: selected ? AppTextWeight.semibold : AppTextWeight.medium,
            ),
          ),
        ),
      ),
    );
  }
}
