//
//  date_entity_actions.dart
//
//  Popup when tapping a textEntityTypeDateTime span: create reminder /
//  add to calendar (official Telegram behavior).
//

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../platform/calendar_actions.dart';
import '../platform/permission_settings_guide.dart';
import '../theme/app_theme.dart';

/// Whether [when] should be treated as date-only (no meaningful clock time).
bool dateEntityIncludeTime(DateTime when) =>
    when.hour != 0 || when.minute != 0 || when.second != 0;

String formatDateEntityHeader(DateTime when, String locale) {
  if (dateEntityIncludeTime(when)) {
    return DateFormat.yMMMd(locale).add_Hm().format(when);
  }
  return DateFormat.yMMMd(locale).format(when);
}

Future<void> showDateEntityActions(
  BuildContext context,
  DateTime when, {
  String? title,
}) async {
  final locale = Localizations.localeOf(context).toString();
  final header = formatDateEntityHeader(when, locale);
  final eventTitle = (title ?? '').trim().isEmpty ? header : title!.trim();
  final includeTime = dateEntityIncludeTime(when);

  Future<void> runReminder() async {
    if (await CalendarActions.wasPermissionDenied(reminders: true)) {
      if (context.mounted) {
        await PermissionSettingsGuide.show(context, DevicePermission.reminders);
      }
      return;
    }
    try {
      await CalendarActions.createReminder(
        when: when,
        title: eventTitle,
        includeTime: includeTime,
      );
    } catch (e) {
      if (context.mounted) {
        showToast(context, AppStrings.t(AppStringKeys.dateEntityActionFailed));
      }
    }
  }

  Future<void> runCalendar() async {
    if (await CalendarActions.wasPermissionDenied(reminders: false)) {
      if (context.mounted) {
        await PermissionSettingsGuide.show(context, DevicePermission.calendar);
      }
      return;
    }
    try {
      await CalendarActions.addToCalendar(
        when: when,
        title: eventTitle,
        includeTime: includeTime,
      );
    } catch (e) {
      if (context.mounted) {
        showToast(context, AppStrings.t(AppStringKeys.dateEntityActionFailed));
      }
    }
  }

  if (isDesktopPlatform) {
    await showGlassDialog<void>(
      context: context,
      title: header,
      content: Builder(
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DateActionTile(
              icon: CupertinoIcons.alarm,
              label: AppStrings.t(AppStringKeys.dateEntityCreateReminder),
              onTap: () {
                Navigator.of(ctx).pop();
                runReminder();
              },
            ),
            _DateActionTile(
              icon: CupertinoIcons.calendar,
              label: AppStrings.t(AppStringKeys.dateEntityAddToCalendar),
              onTap: () {
                Navigator.of(ctx).pop();
                runCalendar();
              },
            ),
          ],
        ),
      ),
      actions: (ctx) => [
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.countryPickerCancel),
          onTap: () => Navigator.of(ctx).pop(),
        ),
      ],
    );
    return;
  }

  final action = await showNavoGlassActionSheet<String>(
    context: context,
    title: header,
    actions: const [
      NavoGlassAction(
        label: AppStringKeys.dateEntityCreateReminder,
        value: 'reminder',
      ),
      NavoGlassAction(
        label: AppStringKeys.dateEntityAddToCalendar,
        value: 'calendar',
      ),
    ],
  );
  if (!context.mounted) return;
  switch (action) {
    case 'reminder':
      await runReminder();
    case 'calendar':
      await runCalendar();
    case null:
      return;
  }
}

class _DateActionTile extends StatelessWidget {
  const _DateActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 22, color: context.colors.action),
            const SizedBox(width: 14),
            Expanded(
              child: Text(label, style: AppTextStyle.bodyLarge(c.textPrimary)),
            ),
          ],
        ),
      ),
    );
  }
}
