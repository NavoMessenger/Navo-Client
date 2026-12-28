import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/mobile_background_settings.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/mobile_background.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_tactile.dart';
import '../../../shared/widgets/section_card.dart';
import '../../../navo/access.dart';
import '../../../navo/display_labels.dart';
import '../../../shared/widgets/ios_settings_rows.dart';

/// Both mobile platforms have a full page; platform-only controls are grouped
/// here rather than duplicating the permission and task-status UI.
class MobileBackgroundSettingsPage extends StatefulWidget {
  const MobileBackgroundSettingsPage({
    super.key,
    this.coordinator,
    this.platform,
  });

  final MobileBackgroundCoordinator? coordinator;
  final TargetPlatform? platform;

  @override
  State<MobileBackgroundSettingsPage> createState() =>
      _MobileBackgroundSettingsPageState();
}

class _MobileBackgroundSettingsPageState
    extends State<MobileBackgroundSettingsPage>
    with WidgetsBindingObserver {
  late final coordinator =
      widget.coordinator ?? MobileBackgroundCoordinator.instance;
  bool get _android =>
      (widget.platform ?? defaultTargetPlatform) == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    coordinator.addListener(_statusChanged);
    unawaited(
      coordinator.initialize().then((_) => coordinator.refreshStatus()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(coordinator.refreshStatus());
    }
  }

  void _statusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    coordinator.removeListener(_statusChanged);
    super.dispose();
  }

  Future<void> _save(
    MobileBackgroundSettings value, {
    String? permission,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.read<SettingsProvider>();
    await settings.setMobileBackground(value);
    // A slower earlier write must not reapply a switch the user just changed.
    if (!identical(settings.mobileBackground, value)) return;
    await coordinator.configure(settings.mobileBackground, l10n);
    if (permission != null) await coordinator.requestPermission(permission);
    await coordinator.refreshStatus();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final value = context.watch<SettingsProvider>().mobileBackground;
    final status = coordinator.status;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        leading: Tooltip(
          message: l.settingsPageBackButton,
          child: IosIconButton(
            icon: Lucide.ArrowLeft,
            color: cs.onSurface,
            size: 22,
            minSize: 44,
            semanticLabel: l.settingsPageBackButton,
            onTap: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: Text(l.backgroundSettingsTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          SectionCard(
            children: _withDividers([
              _toggle(
                'execution',
                Lucide.Activity,
                _android ? l.backgroundAndroidEnabled : l.backgroundIosEnabled,
                ClientAccess.active?.backgroundLabel?.call() ??
                    l.backgroundPrivacyDetail,
                _android ? value.androidEnabled : value.iosEnabled,
                (on) => _save(
                  _android
                      ? value.copyWith(androidEnabled: on)
                      : value.copyWith(iosEnabled: on),
                ),
              ),
              if (_android &&
                  value.androidEnabled &&
                  status.flag('overlaySupported'))
                _toggle(
                  'overlay',
                  Lucide.Layers,
                  l.backgroundOverlay,
                  l.backgroundOverlayDetail,
                  value.overlayEnabled,
                  (on) async {
                    await _save(value.copyWith(overlayEnabled: on));
                    if (mounted &&
                        on &&
                        !coordinator.status.flag('overlayAuthorized')) {
                      await coordinator.openSettings('overlay');
                    }
                  },
                ),
              if (!_android &&
                  value.iosEnabled &&
                  status.flag('liveActivitySupported'))
                _toggle(
                  'liveActivity',
                  Lucide.Timer,
                  l.backgroundLiveActivities,
                  l.backgroundLiveActivitiesDetail,
                  value.liveActivitiesEnabled,
                  (on) => _save(value.copyWith(liveActivitiesEnabled: on)),
                ),
              _toggle(
                'notifications',
                Lucide.Bell,
                l.backgroundNotifications,
                _android
                    ? l.backgroundNotificationsDetail
                    : navoTaskNotificationsDetail(context),
                value.notificationsEnabled,
                (on) => _save(
                  value.copyWith(notificationsEnabled: on),
                  permission: on && !status.flag('notificationsAuthorized')
                      ? 'notifications'
                      : null,
                ),
              ),
            ]),
          ),
          if (_android &&
              value.androidEnabled &&
              value.overlayEnabled &&
              status.flag('overlaySupported') &&
              !status.flag('overlayAuthorized'))
            ListTile(
              title: Text(l.backgroundOverlay),
              subtitle: Text(l.backgroundPermissionDenied),
              onTap: () => coordinator.openSettings('overlay'),
            ),
          if (!_android &&
              value.iosEnabled &&
              value.liveActivitiesEnabled &&
              status.flag('liveActivitySupported') &&
              status.values['liveActivityEnabled'] == false)
            ListTile(
              key: const ValueKey('liveActivitySettings'),
              leading: Icon(Lucide.Lock, color: cs.primary),
              title: Text(l.backgroundSystemSettings),
              subtitle: Text(
                '${l.backgroundLiveActivities} · ${l.backgroundPermissionDenied}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => coordinator.openSettings('liveActivity'),
            ),
          if (!_android &&
              value.iosEnabled &&
              value.liveActivitiesEnabled &&
              status.flag('liveActivityEnabled') &&
              status.flag('liveActivityFailed'))
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(l.backgroundLiveActivities),
              subtitle: Text(l.backgroundRuntimeIdle),
              trailing: TextButton(
                onPressed: coordinator.retryLiveActivity,
                child: Text(l.assistantCopyRetry),
              ),
            ),
          if (value.notificationsEnabled &&
              !status.flag('notificationsAuthorized'))
            ListTile(
              title: Text(l.backgroundNotificationsPermission),
              subtitle: Text(l.backgroundPermissionDenied),
              onTap: () async {
                if (!_android && status.flag('notificationsDenied')) {
                  await coordinator.openSettings('notifications');
                  return;
                }
                await coordinator.requestPermission('notifications');
                await coordinator.refreshStatus();
              },
            ),
          if (status.flag('unavailable') || status.flag('serviceActive'))
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                status.flag('unavailable')
                    ? l.backgroundInterrupted
                    : l.backgroundRuntimeActive,
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _withDividers(List<Widget> rows) => [
    for (var i = 0; i < rows.length; i++) ...[
      if (i > 0) const IosRowDivider(),
      rows[i],
    ],
  ];

  Widget _toggle(
    String key,
    IconData icon,
    String title,
    String detail,
    bool value,
    Future<void> Function(bool) change,
  ) => IosSwitchRow(
    key: ValueKey(key),
    icon: icon,
    label: title,
    subtitle: detail,
    value: value,
    onChanged: (value) => unawaited(change(value)),
  );
}
