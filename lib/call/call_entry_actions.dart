import 'package:flutter/widgets.dart';

import '../components/toast.dart';
import '../platform/permission_settings_guide.dart';
import 'call_manager.dart';

/// Chat and profile entries share permission recovery and asynchronous failure
/// feedback; the manager owns account capture, replacement and signaling.
Future<void> startDirectCallFromUi(
  BuildContext context,
  CallManager manager,
  int userId, {
  required bool video,
}) async {
  if (await PermissionSettingsGuide.explainPriorDenial(
    context,
    DevicePermission.microphone,
  )) {
    return;
  }
  if (!context.mounted) return;
  if (video &&
      await PermissionSettingsGuide.explainPriorDenial(
        context,
        DevicePermission.camera,
      )) {
    return;
  }
  if (!context.mounted) return;
  await manager.startCall(userId, video);
  final error = manager.mediaError;
  if (context.mounted && manager.call == null && error != null) {
    showToast(context, error);
  }
}
