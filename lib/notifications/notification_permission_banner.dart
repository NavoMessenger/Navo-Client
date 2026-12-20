//
//  notification_permission_banner.dart
//
//  Non-dismissible chat-list banner prompting the user to enable system
//  notification permission after they denied the post-login request.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../platform/permission_settings_guide.dart';
import '../theme/app_theme.dart';
import 'notification_controller.dart';

class NotificationPermissionBanner extends StatelessWidget {
  const NotificationPermissionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final brand = context.colors.action;
    return Material(
      color: brand.withValues(alpha: 0.1),
      child: InkWell(
        onTap: () async {
          final notifications = NotificationController.shared;
          await notifications.refreshPermissionBanner();
          if (!context.mounted || notifications.notificationsAvailable) return;
          await PermissionSettingsGuide.show(
            context,
            DevicePermission.notifications,
            onReturn: notifications.refreshPermissionBanner,
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.notifications_off_outlined, size: 16, color: brand),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppStrings.t(AppStringKeys.notificationPermissionBanner),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote(
                    c.textPrimary,
                    weight: AppTextWeight.medium,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                AppStrings.t(AppStringKeys.notificationPermissionOpenSettings),
                style: AppTextStyle.footnote(
                  brand,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
