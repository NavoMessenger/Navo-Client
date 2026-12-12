import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as permissions;
import 'package:url_launcher/url_launcher.dart';

import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../notifications/notification_controller.dart';

enum DevicePermission {
  microphone,
  camera,
  location,
  photos,
  notifications,
  calendar,
  reminders,
  screenRecording,
}

/// The only app-owned path from a denied capability to system settings.
/// Call this on a later feature attempt, never immediately after an OS denial.
abstract final class PermissionSettingsGuide {
  /// Returns true when a prior denial was handled and the feature should stop.
  static Future<bool> explainPriorDenial(
    BuildContext context,
    DevicePermission permission,
  ) async {
    if (!await wasDenied(permission)) return false;
    if (context.mounted) await show(context, permission);
    return true;
  }

  /// Checks for a prior denial without triggering another system prompt.
  static Future<bool> wasDenied(DevicePermission permission) async {
    if (Platform.isIOS || Platform.isAndroid) {
      final target = switch (permission) {
        DevicePermission.microphone => permissions.Permission.microphone,
        DevicePermission.camera => permissions.Permission.camera,
        DevicePermission.photos =>
          Platform.isIOS
              ? permissions.Permission.photosAddOnly
              : permissions.Permission.photos,
        DevicePermission.location => permissions.Permission.locationWhenInUse,
        DevicePermission.notifications => permissions.Permission.notification,
        DevicePermission.calendar ||
        DevicePermission.reminders ||
        DevicePermission.screenRecording => null,
      };
      if (target == null) return false;
      try {
        final status = await target.status;
        return status.isPermanentlyDenied || status.isRestricted;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isMacOS) {
      try {
        final status = await const MethodChannel(
          'navo/permission_settings',
        ).invokeMethod<String>('status', {'permission': permission.name});
        return status == 'denied';
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static Future<bool> show(
    BuildContext context,
    DevicePermission permission, {
    Future<bool> Function()? openSettings,
    Future<void> Function()? onReturn,
  }) async {
    if (permission == DevicePermission.notifications) {
      if (await NotificationController.shared.areNotificationsEnabled()) {
        return false;
      }
      if (!context.mounted) return false;
    }
    final feature = AppStrings.t(_featureKey(permission));
    final accepted = await confirmDialog(
      context,
      title: AppStringKeys.permissionSettingsGuideTitle,
      message: AppStrings.t(AppStringKeys.permissionSettingsGuideBody, {
        'feature': feature,
      }),
      confirmText: AppStringKeys.permissionSettingsOpen,
    );
    if (!accepted) return false;
    if (!context.mounted) return false;

    return openSystemSettings(
      context,
      permission,
      openSettings: openSettings,
      onReturn: onReturn,
    );
  }

  /// Opens settings directly when the caller has already shown the current
  /// permission state and no denial explanation is needed.
  static Future<bool> openSystemSettings(
    BuildContext context,
    DevicePermission permission, {
    Future<bool> Function()? openSettings,
    Future<void> Function()? onReturn,
    bool allowWhenNotificationsEnabled = false,
    String? notificationChannelId,
    @visibleForTesting Future<bool> Function()? notificationsEnabled,
  }) async {
    // Permission prompts stop once authorized. The settings screen can still
    // open the system controls for sound and channel preferences.
    if (permission == DevicePermission.notifications &&
        !allowWhenNotificationsEnabled &&
        await (notificationsEnabled?.call() ??
            NotificationController.shared.areNotificationsEnabled())) {
      return false;
    }
    final resumed = onReturn == null ? null : _waitForReturn();
    bool opened;
    try {
      opened =
          await (openSettings?.call() ??
              _openSettings(
                permission,
                notificationChannelId: notificationChannelId,
              ));
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      resumed?.cancel();
      if (context.mounted) {
        showToast(context, AppStringKeys.permissionSettingsUnavailable);
      }
      return false;
    }
    if (resumed != null) {
      unawaited(
        resumed.future
            .timeout(const Duration(minutes: 2))
            .then((_) => onReturn!())
            .catchError((_) {})
            .whenComplete(resumed.cancel),
      );
    }
    return true;
  }

  static String _featureKey(
    DevicePermission permission,
  ) => switch (permission) {
    DevicePermission.microphone => AppStringKeys.permissionFeatureMicrophone,
    DevicePermission.camera => AppStringKeys.permissionFeatureCamera,
    DevicePermission.location => AppStringKeys.permissionFeatureLocation,
    DevicePermission.photos => AppStringKeys.permissionFeaturePhotos,
    DevicePermission.notifications =>
      AppStringKeys.permissionFeatureNotifications,
    DevicePermission.calendar => AppStringKeys.permissionFeatureCalendar,
    DevicePermission.reminders => AppStringKeys.permissionFeatureReminders,
    DevicePermission.screenRecording => AppStringKeys.permissionFeatureScreen,
  };

  static Future<bool> _openSettings(
    DevicePermission permission, {
    String? notificationChannelId,
  }) async {
    if (permission == DevicePermission.notifications &&
        (Platform.isAndroid || Platform.isIOS)) {
      try {
        final channel = Platform.isAndroid
            ? const MethodChannel('navo/android_notifications')
            : const MethodChannel('navo/push');
        if (await channel.invokeMethod<bool>('openNotificationSettings', {
              'channelId': notificationChannelId,
            }) ==
            true) {
          return true;
        }
      } on PlatformException {
        // Fall back to general app settings on devices without the shortcut.
      } on MissingPluginException {
        // The current engine may not have an activity settings channel.
      }
    }
    if (Platform.isAndroid || Platform.isIOS) {
      return permissions.openAppSettings();
    }
    if (Platform.isMacOS) {
      return await const MethodChannel(
            'navo/permission_settings',
          ).invokeMethod<bool>('open') ??
          false;
    }
    if (Platform.isWindows) {
      final page = switch (permission) {
        DevicePermission.microphone => 'privacy-microphone',
        DevicePermission.camera => 'privacy-webcam',
        DevicePermission.location => 'privacy-location',
        DevicePermission.notifications => 'notifications',
        DevicePermission.photos ||
        DevicePermission.calendar ||
        DevicePermission.reminders ||
        DevicePermission.screenRecording => null,
      };
      if (page == null) return false;
      return launchUrl(
        Uri.parse('ms-settings:$page'),
        mode: LaunchMode.externalApplication,
      );
    }
    return false;
  }
}

class _ResumeWaiter extends WidgetsBindingObserver {
  final Completer<void> _completer = Completer<void>();
  bool _leftApp = false;

  Future<void> get future => _completer.future;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _leftApp = true;
    } else if (_leftApp && !_completer.isCompleted) {
      _completer.complete();
    }
  }

  void cancel() => WidgetsBinding.instance.removeObserver(this);
}

_ResumeWaiter _waitForReturn() {
  final waiter = _ResumeWaiter();
  WidgetsBinding.instance.addObserver(waiter);
  return waiter;
}
