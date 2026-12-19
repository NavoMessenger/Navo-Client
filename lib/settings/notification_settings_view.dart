//
//  notification_settings_view.dart
//
//  Simple application notification defaults. Per-chat and per-topic
//  exceptions are intentionally managed only from their own screens.
//

import 'package:navo/components/section_label.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../notifications/android_notification_channels.dart';
import '../notifications/notification_controller.dart';
import '../notifications/notification_delivery_preferences.dart';
import '../notifications/notification_scope_settings.dart';
import '../notifications/push_device_registrar.dart';
import '../platform/permission_settings_guide.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';

class NotificationSettingsView extends StatefulWidget {
  const NotificationSettingsView({super.key});

  @override
  State<NotificationSettingsView> createState() =>
      _NotificationSettingsViewState();
}

class _NotificationSettingsViewState extends State<NotificationSettingsView> {
  static const _muteForever = 2147483647;
  static const _private = 'notificationSettingsScopePrivateChats';
  static const _group = 'notificationSettingsScopeGroupChats';
  static const _channel = 'notificationSettingsScopeChannelChats';
  static const _scopes = [_private, _group, _channel];

  final TdClient _client = TdClient.shared;
  late final NotificationScopeSettings _settings;
  bool _loading = true;
  StreamSubscription<TdScopedUpdate>? _updatesSub;
  late final int _clientId = _client.requestClientId;
  bool _advancedExpanded = false;
  bool _deliveryWriteInProgress = false;

  @override
  void initState() {
    super.initState();
    _settings = NotificationScopeSettings(
      query: (request) => _client.queryTo(request, _clientId),
      isCurrent: () => _client.requestClientId == _clientId,
      onWriteFailure: () {
        if (mounted) {
          showToast(context, AppStringKeys.topicPostContentActionFailed);
        }
      },
    )..addListener(_settingsChanged);
    _load();
    unawaited(NotificationController.shared.refreshPermissionBanner());
    _updatesSub = _client.subscribeAll().listen(_handleUpdate);
  }

  @override
  void dispose() {
    _updatesSub?.cancel();
    _settings.dispose();
    super.dispose();
  }

  void _settingsChanged() {
    if (mounted) setState(() {});
  }

  void _handleUpdate(TdScopedUpdate event) {
    if (event.clientId != _clientId || _client.requestClientId != _clientId) {
      return;
    }
    final update = event.update;
    if (update.type != 'updateScopeNotificationSettings') return;
    final scope = update.obj('scope')?.type;
    final settings = update.obj('notification_settings');
    if (!mounted ||
        scope == null ||
        settings == null ||
        !_settings.hasScope(scope)) {
      return;
    }
    _settings.accept(scope, settings);
  }

  Future<void> _load() async {
    await _settings.load(_scopes);
    if (mounted && _client.requestClientId == _clientId) {
      setState(() => _loading = false);
    }
  }

  bool _enabled(String scope) =>
      (_settings.settings(scope)?.integer('mute_for') ?? 0) == 0;

  bool _preview(String scope) =>
      _settings.settings(scope)?.boolean('show_preview') ?? true;

  bool _hasSound(String scope) => notificationSoundEnabled(
    _settings.settings(scope)?.int64('sound_id') ?? 0,
  );

  void _toggleScope(String scope, bool enabled) {
    unawaited(
      _settings.setOverrides({
        scope: {'mute_for': enabled ? 0 : _muteForever},
      }),
    );
  }

  void _togglePreviewForAll(bool enabled) {
    unawaited(
      _settings.setOverrides({
        for (final scope in _scopes) scope: {'show_preview': enabled},
      }),
    );
  }

  void _toggleSoundForAll(bool enabled) {
    unawaited(
      _settings.setOverrides({
        for (final scope in _scopes)
          scope: {
            'sound_id': notificationSoundForToggle(
              _settings.settings(scope)?.int64('sound_id') ?? 0,
              enabled,
            ),
          },
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.notificationTitle)),
            if (_loading)
              const Expanded(
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  ),
                ),
              )
            else
              Expanded(
                child: NavoPageContent(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xxl,
                      14,
                      AppSpacing.xxl,
                      24,
                    ),
                    children: [
                      _deliverySettings(),
                      _card([
                        _toggle(
                          HeroAppIcons.circleUser.data,
                          AppTheme.brand,
                          AppStrings.t(
                            AppStringKeys.notificationPrivateMessages,
                          ),
                          _enabled(_private),
                          (value) => _toggleScope(_private, value),
                        ),
                        const InsetDivider(leadingInset: 56),
                        _toggle(
                          HeroAppIcons.users.data,
                          AppTheme.brand,
                          AppStrings.t(AppStringKeys.notificationGroupMessages),
                          _enabled(_group),
                          (value) => _toggleScope(_group, value),
                        ),
                        const InsetDivider(leadingInset: 56),
                        _toggle(
                          HeroAppIcons.grip.data,
                          AppTheme.brand,
                          AppStrings.t(AppStringKeys.topicChatChannelMessages),
                          _enabled(_channel),
                          (value) => _toggleScope(_channel, value),
                        ),
                      ]),
                      _sectionTitle(
                        Localizations.localeOf(context).languageCode == 'zh'
                            ? '显示内容'
                            : 'Appearance',
                      ),
                      _card([
                        _toggle(
                          HeroAppIcons.file.data,
                          AppTheme.brand,
                          AppStrings.t(AppStringKeys.notificationPreview),
                          _scopes.every(_preview),
                          _togglePreviewForAll,
                        ),
                        const InsetDivider(leadingInset: 56),
                        _toggle(
                          HeroAppIcons.volumeHigh.data,
                          AppTheme.brand,
                          AppStrings.t(AppStringKeys.notificationSound),
                          _scopes.every(_hasSound),
                          _toggleSoundForAll,
                        ),
                      ]),
                      _notificationOptions(),
                      _advancedDeliverySettings(),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) => SettingsCard.rows(children: children);

  Future<void> _openSystemNotificationPermission() async {
    final notifications = NotificationController.shared;
    await notifications.refreshPermissionBanner();
    if (!mounted) return;
    if (notifications.notificationsAvailable) {
      return;
    }
    await PermissionSettingsGuide.show(
      context,
      DevicePermission.notifications,
      onReturn: notifications.refreshPermissionBanner,
    );
  }

  Future<void> _openSystemNotificationSettings({String? channelId}) async {
    await PermissionSettingsGuide.openSystemSettings(
      context,
      DevicePermission.notifications,
      allowWhenNotificationsEnabled: true,
      notificationChannelId: channelId,
      onReturn: NotificationController.shared.refreshPermissionBanner,
    );
  }

  Widget _systemSoundRow(String title, bool enabled, {String? channelId}) =>
      _navigationRow(
        HeroAppIcons.volumeHigh.data,
        AppTheme.brand,
        AppStrings.t(title),
        AppStrings.t(
          enabled
              ? AppStringKeys.notificationSystemSoundAllowed
              : AppStringKeys.notificationSystemSoundOff,
        ),
        () => unawaited(_openSystemNotificationSettings(channelId: channelId)),
      );

  Widget _deliverySettings() {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final preferences = NotificationDeliveryPreferences.shared;
    final push = PushDeviceRegistrar.shared;
    final notifications = NotificationController.shared;
    return ListenableBuilder(
      listenable: Listenable.merge([
        preferences,
        push.remotePushCapabilityRevision,
        push.remotePushDeliveryState,
        notifications.permissionStateRevision,
      ]),
      builder: (context, _) {
        final remotePlatform =
            Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
        final permissionAvailable = notifications.notificationsAvailable;
        final anyDeliveryEnabled =
            preferences.localAlertsEnabled ||
            (remotePlatform && preferences.remotePushEnabled);
        final permissionText = AppStrings.t(
          Platform.isWindows
              ? AppStringKeys.notificationSystemManage
              : permissionAvailable
              ? AppStringKeys.notificationSystemAllowed
              : AppStringKeys.notificationSystemOff,
        );
        final messageSound = notifications.systemMessageSoundEnabled;
        final backgroundSound = notifications.systemBackgroundSoundEnabled;
        final masterSubtitle = !permissionAvailable
            ? (zh ? '需要在系统设置中允许通知' : 'Allow notifications in system settings')
            : _deliveryWriteInProgress
            ? (zh ? '正在更新通知设置…' : 'Updating notification settings…')
            : anyDeliveryEnabled
            ? (zh ? '接收新消息通知' : 'Receive notifications for new messages')
            : (zh ? '所有通知均已关闭' : 'All notifications are off');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sectionTitle(zh ? '通知' : 'Notifications'),
            _card([
              _deliveryToggle(
                HeroAppIcons.bell.data,
                AppTheme.brand,
                zh ? '允许通知' : 'Allow notifications',
                masterSubtitle,
                anyDeliveryEnabled,
                _deliveryWriteInProgress
                    ? null
                    : (enabled) => _setAllNotificationsEnabled(
                        enabled,
                        remotePlatform: remotePlatform,
                      ),
                onInfoTap: !permissionAvailable
                    ? () => unawaited(_openSystemNotificationPermission())
                    : null,
              ),
              const InsetDivider(leadingInset: 56),
              _navigationRow(
                HeroAppIcons.gear.data,
                AppTheme.brand,
                AppStrings.t(AppStringKeys.notificationSystemSettings),
                permissionText,
                () => unawaited(_openSystemNotificationSettings()),
              ),
              if (permissionAvailable && messageSound != null) ...[
                const InsetDivider(leadingInset: 56),
                _systemSoundRow(
                  AppStringKeys.notificationSystemMessageSound,
                  messageSound,
                  channelId: Platform.isAndroid
                      ? androidMessageChannel.id
                      : null,
                ),
              ],
              if (permissionAvailable &&
                  push.transport == PushTransport.androidFcm &&
                  backgroundSound != null) ...[
                const InsetDivider(leadingInset: 56),
                _systemSoundRow(
                  AppStringKeys.notificationSystemBackgroundSound,
                  backgroundSound,
                  channelId: androidBackgroundMessageChannel.id,
                ),
              ],
            ]),
            _sectionTitle(zh ? '消息类型' : 'Message types'),
          ],
        );
      },
    );
  }

  Future<void> _setAllNotificationsEnabled(
    bool enabled, {
    required bool remotePlatform,
  }) async {
    if (_deliveryWriteInProgress) return;
    setState(() => _deliveryWriteInProgress = true);
    try {
      await NotificationController.shared.setLocalAlertsEnabled(enabled);
      if (remotePlatform) {
        final push = PushDeviceRegistrar.shared;
        if (enabled &&
            push.remotePushSupport == RemotePushSupport.unavailable) {
          return;
        }
        await push.setRemotePushEnabled(enabled);
      }
      if (enabled) {
        unawaited(NotificationController.shared.requestPermissionsAfterLogin());
      }
    } finally {
      if (mounted) setState(() => _deliveryWriteInProgress = false);
    }
  }

  Widget _notificationOptions() {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final preferences = NotificationDeliveryPreferences.shared;
    Widget option(
      NotificationOption key,
      IconData icon,
      String title,
      String description,
    ) => _deliveryToggle(
      icon,
      AppTheme.brand,
      title,
      description,
      preferences.allows(key),
      (value) => NotificationController.shared.setOption(key, value),
    );
    return ListenableBuilder(
      listenable: preferences,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(zh ? '通知操作' : 'Notification actions'),
          _card([
            option(
              NotificationOption.reply,
              Icons.reply_rounded,
              zh ? '快捷回复' : 'Quick reply',
              zh ? '仅可发言的聊天' : 'Only in chats you can write to',
            ),
            const InsetDivider(leadingInset: 56),
            option(
              NotificationOption.read,
              Icons.done_all_rounded,
              AppStrings.t(AppStringKeys.chatListMarkRead),
              zh ? '从通知直接标记已读' : 'Mark as read from the notification',
            ),
            const InsetDivider(leadingInset: 56),
            option(
              NotificationOption.group,
              Icons.layers_outlined,
              zh ? '合并连续消息' : 'Group consecutive messages',
              zh
                  ? '同一聊天或话题每 3 秒最多响一次'
                  : 'One sound per chat or topic every 3 seconds',
            ),
          ]),
          _sectionTitle(zh ? '本机通知内容' : 'Local notification content'),
          _card([
            option(
              NotificationOption.sender,
              Icons.person_outline_rounded,
              zh ? '显示发送者' : 'Show sender',
              zh ? '关闭后同时隐藏正文和图片' : 'Turn off to also hide text and images',
            ),
            const InsetDivider(leadingInset: 56),
            option(
              NotificationOption.media,
              Icons.image_outlined,
              zh ? '头像和缩略图' : 'Avatars and thumbnails',
              zh
                  ? '仅在允许预览时使用已缓存图片'
                  : 'Use cached images when previews are allowed',
            ),
            const InsetDivider(leadingInset: 56),
            option(
              NotificationOption.account,
              Icons.switch_account_outlined,
              zh ? '显示所属账号' : 'Show receiving account',
              zh ? '登录多个账号时显示' : 'When signed in to multiple accounts',
            ),
          ]),
          if (Platform.isIOS || Platform.isMacOS)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
              child: Text(
                zh
                    ? '系统直接展示的远程通知可能使用不同的预览和分组方式。'
                    : 'Remote alerts shown directly by the system can use different previews and grouping.',
                style: AppTextStyle.body(context.colors.textSecondary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _advancedDeliverySettings() {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final preferences = NotificationDeliveryPreferences.shared;
    final push = PushDeviceRegistrar.shared;
    final notifications = NotificationController.shared;
    final remotePlatform =
        Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
    return ListenableBuilder(
      listenable: Listenable.merge([
        preferences,
        notifications.permissionStateRevision,
        push.remotePushCapabilityRevision,
        push.remotePushDeliveryState,
      ]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(zh ? '高级设置' : 'Advanced'),
          _card([
            _disclosureRow(
              HeroAppIcons.sliders.data,
              const Color(0xFF64748B),
              zh ? '通知送达方式' : 'Notification delivery',
              !notifications.notificationsAvailable
                  ? (zh ? '系统通知未授权' : 'System notifications unavailable')
                  : remotePlatform
                  ? _remotePushStatusText(
                      push.remotePushDeliveryState.value,
                      zh: zh,
                    )
                  : (zh
                        ? 'Windows 仅支持本地通知'
                        : 'Windows uses local notifications only'),
              _advancedExpanded,
              () => setState(() => _advancedExpanded = !_advancedExpanded),
            ),
            if (_advancedExpanded) ...[
              const InsetDivider(leadingInset: 56),
              _deliveryToggle(
                HeroAppIcons.bell.data,
                AppTheme.brand,
                zh ? '应用内通知' : 'In-app notifications',
                zh ? 'Navo 正在运行时显示提醒' : 'Show alerts while Navo is running',
                preferences.localAlertsEnabled,
                notifications.setLocalAlertsEnabled,
              ),
              if (remotePlatform) ...[
                const InsetDivider(leadingInset: 56),
                _deliveryToggle(
                  HeroAppIcons.cloudArrowDown.data,
                  AppTheme.brand,
                  zh ? '后台远程推送' : 'Background remote push',
                  _remotePushStatusText(
                    push.remotePushDeliveryState.value,
                    zh: zh,
                  ),
                  preferences.remotePushEnabled,
                  push.remotePushSupport == RemotePushSupport.unavailable &&
                          !preferences.remotePushEnabled
                      ? null
                      : push.setRemotePushEnabled,
                ),
              ],
            ],
          ]),
        ],
      ),
    );
  }

  Widget _sectionTitle(String value) => NavoSectionLabel(
    title: Text(value),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _deliveryToggle(
    IconData icon,
    Color color,
    String title,
    String subtitle,
    bool value,
    Future<void> Function(bool)? onChanged, {
    VoidCallback? onInfoTap,
  }) {
    final colors = context.colors;
    return SizedBox(
      height: 66,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(
                icon,
                size: 15,
                color: readableForeground(color, minimumContrast: 3),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onInfoTap,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTextStyle.bodyLarge(colors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(colors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
            NavoGlassSwitch(
              value: value,
              activeColor: AppTheme.brand,
              onChanged: onChanged == null
                  ? null
                  : (next) => unawaited(onChanged(next)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navigationRow(
    IconData icon,
    Color color,
    String title,
    String subtitle,
    VoidCallback? onTap,
  ) => _actionRow(
    icon: icon,
    color: color,
    title: title,
    subtitle: subtitle,
    trailing: null,
    showChevron: onTap != null,
    onTap: onTap,
  );

  Widget _disclosureRow(
    IconData icon,
    Color color,
    String title,
    String subtitle,
    bool expanded,
    VoidCallback onTap,
  ) => _actionRow(
    icon: icon,
    color: color,
    title: title,
    subtitle: subtitle,
    trailing: Icon(
      expanded ? CupertinoIcons.chevron_down : CupertinoIcons.chevron_forward,
      size: 15,
    ),
    onTap: onTap,
  );

  Widget _actionRow({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required Widget? trailing,
    bool showChevron = false,
    required VoidCallback? onTap,
  }) {
    final colors = context.colors;
    return NavigationRow(
      onTap: onTap,
      minHeight: 66,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Icon(
          icon,
          size: 15,
          color: readableForeground(color, minimumContrast: 3),
        ),
      ),
      title: Text(title, style: AppTextStyle.bodyLarge(colors.textPrimary)),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.body(colors.textSecondary),
      ),
      trailing: trailing == null
          ? null
          : IconTheme(
              data: IconThemeData(color: colors.textSecondary),
              child: trailing,
            ),
      showChevron: showChevron,
    );
  }

  String _remotePushStatusText(
    RemotePushDeliveryState state, {
    required bool zh,
  }) => switch (state) {
    RemotePushDeliveryState.enabling =>
      zh ? '正在开启远程推送' : 'Enabling remote push',
    RemotePushDeliveryState.waitingForSystemRegistration =>
      zh ? '等待系统推送注册' : 'Waiting for system push registration',
    RemotePushDeliveryState.registrationRejected =>
      zh ? '推送注册暂不可用，稍后自动重试' : 'Push registration unavailable. Retrying later',
    RemotePushDeliveryState.enabled => zh ? '远程推送已开启' : 'Remote push is on',
    RemotePushDeliveryState.disabling =>
      zh ? '正在关闭远程推送' : 'Disabling remote push',
    RemotePushDeliveryState.disabled => zh ? '远程推送已关闭' : 'Remote push is off',
    RemotePushDeliveryState.rateLimited =>
      zh ? '请求频繁，稍后自动重试' : 'Too many requests. Retrying later',
    RemotePushDeliveryState.retryRequired =>
      zh ? '等待网络恢复后重试' : 'Waiting for network to retry',
    RemotePushDeliveryState.unavailable =>
      zh ? '此设备不支持远程推送' : 'Remote push is unavailable',
  };

  Widget _toggle(
    IconData icon,
    Color color,
    String title,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    final colors = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(
                icon,
                size: 15,
                color: readableForeground(color, minimumContrast: 3),
              ),
            ),
            const SizedBox(width: 12),
            Text(title, style: AppTextStyle.bodyLarge(colors.textPrimary)),
            const Spacer(),
            NavoGlassSwitch(
              value: value,
              activeColor: AppTheme.brand,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}
