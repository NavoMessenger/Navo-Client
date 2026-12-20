//
//  general_settings_view.dart
//
//  通用 (General): storage controls and general chat preference toggles. Port
//  of the Swift `GeneralSettingsView` / `GeneralSettingsViewModel`.
//

import '../platform/widget_storage.dart';
import 'package:navo/components/section_label.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/app/navo_router.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../platform/telegram_protocol_handler.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'api_credentials_view.dart';
import 'auto_download_media_controller.dart';
import 'download_manager_view.dart';
import 'package:navo/components/navo_glass_components.dart';

class GeneralSettingsView extends StatefulWidget {
  const GeneralSettingsView({super.key});

  @override
  State<GeneralSettingsView> createState() => _GeneralSettingsViewState();
}

class _GeneralSettingsViewState extends State<GeneralSettingsView>
    with WidgetsBindingObserver {
  String _cacheSize = '—';
  bool _loadingCache = true;
  bool _clearing = false;
  TelegramProtocolHandlerStatus _telegramLinkStatus =
      TelegramProtocolHandlerStatus.unsupported;
  bool _updatingTelegramLinkHandler = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadCache();
    unawaited(_loadTelegramLinkStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_loadTelegramLinkStatus());
    }
  }

  Future<void> _loadTelegramLinkStatus() async {
    final status = await TelegramProtocolHandler.status();
    if (mounted) setState(() => _telegramLinkStatus = status);
  }

  Future<void> _requestTelegramLinkHandler() async {
    if (_updatingTelegramLinkHandler) return;
    setState(() => _updatingTelegramLinkHandler = true);
    final opened = await TelegramProtocolHandler.requestDefaultHandler();
    if (!mounted) return;
    setState(() => _updatingTelegramLinkHandler = false);
    await _loadTelegramLinkStatus();
    if (!mounted) return;
    if (!opened) {
      showToast(context, AppStringKeys.telegramLinksUpdateFailed);
    } else if (Platform.isMacOS &&
        _telegramLinkStatus == TelegramProtocolHandlerStatus.defaultHandler) {
      showToast(context, AppStringKeys.telegramLinksUpdated);
    }
  }

  Future<void> _loadCache() async {
    setState(() => _loadingCache = true);
    try {
      final stats = await TdClient.shared.query({
        '@type': 'getStorageStatisticsFast',
      });
      _cacheSize = _formatBytes(stats.int64('files_size') ?? 0);
    } catch (_) {
      _cacheSize = '—';
    }
    if (mounted) setState(() => _loadingCache = false);
  }

  Future<void> _clearCache() async {
    setState(() => _clearing = true);
    try {
      await TdClient.shared.query({
        '@type': 'optimizeStorage',
        'size': 0,
        'ttl': 0,
        'count': 0,
        'immunity_delay': 0,
        'chat_limit': 0,
        'return_deleted_file_statistics': false,
      });
      TdFileCenter.shared.clearAllCachedPaths(slot: TdClient.shared.activeSlot);
      final me = await TdClient.shared.query({'@type': 'getMe'});
      await WidgetStorageControl.clearOwner(me.int64('id') ?? 0);
    } catch (_) {
      // Still refresh size below; toast if needed on next load.
    }
    if (mounted) setState(() => _clearing = false);
    await _loadCache();
  }

  static String _formatBytes(int bytes) {
    final b = bytes < 0 ? 0 : bytes;
    if (b < 1024) return '$b B';
    const units = ['KB', 'MB', 'GB'];
    var size = b / 1024;
    var i = 0;
    while (size >= 1024 && i < units.length - 1) {
      size /= 1024;
      i++;
    }
    return '${size.toStringAsFixed(1)} ${units[i]}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.generalTitle)),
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
                    _storageCard(),
                    const SizedBox(height: 14),
                    _telegramLinksCard(),
                    const SizedBox(height: 14),
                    _autoDownloadCard(),
                    const SizedBox(height: 14),
                    _accelerationCard(),
                    const SizedBox(height: 14),
                    _chatCard(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) => NavoSectionLabel(
    title: Text(title.l10n(context)),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _accelerationCard() {
    return _card([
      _navRow(
        HeroAppIcons.cloudArrowDown.data,
        context.colors.action,
        AppStrings.t(AppStringKeys.apiCredentialsTitle),
        '',
        () => NavoRouter.pushPage<void>(context, const ApiCredentialsView()),
      ),
    ]);
  }

  Widget _autoDownloadCard() {
    final auto = context.watch<AutoDownloadMediaController>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(AppStrings.t(AppStringKeys.generalAutoDownloadMedia)),
        _sectionHeader(
          AppStrings.t(AppStringKeys.generalAutoDownloadMobileData),
        ),
        _card([
          _toggleRowWithSubtitle(
            HeroAppIcons.image.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.generalAutoDownloadHighResImages),
            auto.mobileHighResImages
                ? AppStrings.t(AppStringKeys.generalAutoDownloadHighResImages)
                : AppStrings.t(AppStringKeys.generalAutoDownloadDisabled),
            auto.mobileHighResImages,
            false,
            (value) =>
                _setAutoDownload(() => auto.setMobileHighResImages(value)),
          ),
          const InsetDivider(leadingInset: 56),
          _toggleRowWithSubtitle(
            HeroAppIcons.camera.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.sharedMediaVideos),
            '≤ 16 MB',
            auto.mobileVideos,
            false,
            (value) => _setAutoDownload(() => auto.setMobileVideos(value)),
          ),
          const InsetDivider(leadingInset: 56),
          _toggleRowWithSubtitle(
            HeroAppIcons.file.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.sharedMediaChatFiles),
            '≤ 8 MB',
            auto.mobileFiles,
            false,
            (value) => _setAutoDownload(() => auto.setMobileFiles(value)),
          ),
          const InsetDivider(leadingInset: 56),
          _toggleRowWithSubtitle(
            HeroAppIcons.music.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.generalAutoDownloadNextAudio),
            '',
            auto.mobileNextAudio,
            false,
            (value) => _setAutoDownload(() => auto.setMobileNextAudio(value)),
          ),
        ]),
        const SizedBox(height: 14),
        _sectionHeader(AppStrings.t(AppStringKeys.generalAutoDownloadWifi)),
        _card([
          _toggleRowWithSubtitle(
            HeroAppIcons.image.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.generalAutoDownloadHighResImages),
            auto.wifiHighResImages
                ? AppStrings.t(AppStringKeys.generalAutoDownloadHighResImages)
                : AppStrings.t(AppStringKeys.generalAutoDownloadDisabled),
            auto.wifiHighResImages,
            false,
            (value) => _setAutoDownload(() => auto.setWifiHighResImages(value)),
          ),
          const InsetDivider(leadingInset: 56),
          _toggleRowWithSubtitle(
            HeroAppIcons.camera.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.sharedMediaVideos),
            '≤ 64 MB',
            auto.wifiVideos,
            false,
            (value) => _setAutoDownload(() => auto.setWifiVideos(value)),
          ),
          const InsetDivider(leadingInset: 56),
          _toggleRowWithSubtitle(
            HeroAppIcons.file.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.sharedMediaChatFiles),
            '≤ 32 MB',
            auto.wifiFiles,
            false,
            (value) => _setAutoDownload(() => auto.setWifiFiles(value)),
          ),
          const InsetDivider(leadingInset: 56),
          _toggleRowWithSubtitle(
            HeroAppIcons.music.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.generalAutoDownloadNextAudio),
            '',
            auto.wifiNextAudio,
            false,
            (value) => _setAutoDownload(() => auto.setWifiNextAudio(value)),
          ),
        ]),
        if (isDesktopPlatform) ...[
          const SizedBox(height: 14),
          _sectionHeader(
            AppStrings.t(AppStringKeys.generalAutoDownloadDesktop),
          ),
          _card([
            _toggleRowWithSubtitle(
              HeroAppIcons.image.data,
              context.colors.action,
              AppStrings.t(AppStringKeys.generalAutoDownloadHighResImages),
              '≤ 20 MB',
              auto.otherHighResImages,
              false,
              (value) =>
                  _setAutoDownload(() => auto.setOtherHighResImages(value)),
            ),
            const InsetDivider(leadingInset: 56),
            _toggleRowWithSubtitle(
              HeroAppIcons.camera.data,
              context.colors.action,
              AppStrings.t(AppStringKeys.sharedMediaVideos),
              '≤ 100 MB',
              auto.otherVideos,
              false,
              (value) => _setAutoDownload(() => auto.setOtherVideos(value)),
            ),
            const InsetDivider(leadingInset: 56),
            _toggleRowWithSubtitle(
              HeroAppIcons.file.data,
              context.colors.action,
              AppStrings.t(AppStringKeys.sharedMediaChatFiles),
              '≤ 100 MB',
              auto.otherFiles,
              false,
              (value) => _setAutoDownload(() => auto.setOtherFiles(value)),
            ),
            const InsetDivider(leadingInset: 56),
            _toggleRowWithSubtitle(
              HeroAppIcons.music.data,
              context.colors.action,
              AppStrings.t(AppStringKeys.generalAutoDownloadNextAudio),
              '',
              auto.otherNextAudio,
              false,
              (value) => _setAutoDownload(() => auto.setOtherNextAudio(value)),
            ),
          ]),
        ],
        const SizedBox(height: 10),
        _card([
          _navRow(
            HeroAppIcons.arrowsRotate.data,
            context.colors.textSecondary,
            AppStrings.t(AppStringKeys.summarySettingsRestoreDefaults),
            '',
            () => _setAutoDownload(auto.resetRecommended),
          ),
        ]),
      ],
    );
  }

  Future<void> _setAutoDownload(Future<void> Function() update) async {
    try {
      await update();
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.generalAutoDownloadFailed),
        );
      }
    }
  }

  Widget _iconBadge(IconData icon, Color color) => Container(
    width: 28,
    height: 28,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(AppRadius.small),
    ),
    child: Icon(icon, size: 15, color: Colors.white),
  );

  Widget _card(List<Widget> children) {
    return SettingsCard.rows(children: children);
  }

  Widget _storageCard() {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(AppStrings.t(AppStringKeys.generalStorage)),
        _card([
          SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _iconBadge(
                    HeroAppIcons.solidFolder.data,
                    context.colors.action,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    AppStrings.t(AppStringKeys.generalCacheSize),
                    style: AppTextStyle.bodyLarge(c.textPrimary),
                  ),
                  const Spacer(),
                  if (_loadingCache)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Text(_cacheSize, style: AppTextStyle.body(c.textSecondary)),
                ],
              ),
            ),
          ),
          const InsetDivider(leadingInset: 56),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _clearing || _loadingCache ? null : _clearCache,
            child: SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Text(
                      _clearing
                          ? AppStrings.t(AppStringKeys.generalClearingCache)
                          : AppStrings.t(AppStringKeys.generalClearCache),
                      style: AppTextStyle.bodyLarge(context.colors.danger),
                    ),
                    const Spacer(),
                    if (_clearing)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const InsetDivider(leadingInset: 56),
          _navRow(
            HeroAppIcons.download.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.downloadManagerTitle),
            '',
            () => openDownloadsManager(context),
          ),
        ]),
      ],
    );
  }

  Widget _telegramLinksCard() {
    final c = context.colors;
    final statusText = switch (_telegramLinkStatus) {
      TelegramProtocolHandlerStatus.defaultHandler =>
        AppStringKeys.telegramLinksDefault,
      TelegramProtocolHandlerStatus.otherHandler =>
        AppStringKeys.telegramLinksNotDefault,
      TelegramProtocolHandlerStatus.systemManaged =>
        AppStringKeys.telegramLinksSystemManaged,
      TelegramProtocolHandlerStatus.unsupported =>
        AppStringKeys.telegramLinksSystemManaged,
    };
    final canConfigure =
        !Platform.isIOS &&
        _telegramLinkStatus != TelegramProtocolHandlerStatus.unsupported;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(AppStrings.t(AppStringKeys.telegramLinksTitle)),
        _card([
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _iconBadge(HeroAppIcons.link.data, context.colors.action),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(statusText),
                        style: AppTextStyle.bodyLarge(c.textPrimary),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        AppStrings.t(
                          Platform.isIOS
                              ? AppStringKeys.telegramLinksIosLimitation
                              : AppStringKeys.telegramLinksDescription,
                        ),
                        style: AppTextStyle.body(c.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (canConfigure) ...[
            const InsetDivider(leadingInset: 56),
            NavigationRow(
              onTap: _updatingTelegramLinkHandler
                  ? null
                  : _requestTelegramLinkHandler,
              minHeight: 52,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              title: Text(
                AppStrings.t(
                  Platform.isMacOS
                      ? AppStringKeys.telegramLinksSetDefault
                      : AppStringKeys.telegramLinksOpenSettings,
                ),
                style: AppTextStyle.bodyLarge(c.textPrimary),
              ),
              trailing: _updatingTelegramLinkHandler
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    )
                  : null,
            ),
          ],
        ]),
      ],
    );
  }

  Widget _chatCard() {
    final theme = context.watch<ThemeController>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(AppStrings.t(AppStringKeys.audioSearchChatTab)),
        _card([
          _toggleRow(
            HeroAppIcons.reply.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.generalSendMessageWithEnter),
            theme.enterToSend,
            (v) => theme.enterToSend = v,
          ),
          const InsetDivider(leadingInset: 56),
          _toggleRow(
            HeroAppIcons.download.data,
            context.colors.action,
            AppStrings.t(AppStringKeys.generalOpenChatAtLatestMessage),
            theme.openChatsAtLatest,
            (v) => theme.openChatsAtLatest = v,
          ),
        ]),
      ],
    );
  }

  Widget _toggleRow(
    IconData icon,
    Color color,
    String title,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    final c = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _iconBadge(icon, color),
            const SizedBox(width: 12),
            Text(
              title.l10n(context),
              style: AppTextStyle.bodyLarge(c.textPrimary),
            ),
            const Spacer(),
            NavoGlassSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }

  Widget _toggleRowWithSubtitle(
    IconData icon,
    Color color,
    String title,
    String subtitle,
    bool value,
    bool disabled,
    ValueChanged<bool> onChanged,
  ) {
    final c = context.colors;
    return SizedBox(
      height: 66,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _iconBadge(icon, color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.l10n(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.title(c.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle.l10n(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(c.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            NavoGlassSwitch(
              value: value,
              onChanged: disabled ? null : onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _navRow(
    IconData icon,
    Color color,
    String title,
    String value,
    VoidCallback onTap,
  ) {
    final c = context.colors;
    return NavigationRow(
      onTap: onTap,
      minHeight: 52,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      leading: _iconBadge(icon, color),
      title: Text(
        title.l10n(context),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.bodyLarge(c.textPrimary),
      ),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 150),
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: AppTextStyle.body(c.textSecondary),
        ),
      ),
    );
  }
}
