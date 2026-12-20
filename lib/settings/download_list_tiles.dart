//
//  download_list_tiles.dart
//
//  Shared download list rows for SearchView downloads tab and settings.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../app/navo_router.dart';
import '../chat/document_file_row.dart';
import '../chat/media_save.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/glass_popup_menu.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../platform/download_file_name.dart';
import '../platform/export_local_file.dart';
import '../platform/open_local_file.dart';
import '../platform/resolve_downloaded_path.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';

import 'download_coordinator.dart';
import 'download_manager_controller.dart';

/// One account-scoped list for every explicit download state.
class DownloadListBody extends StatelessWidget {
  const DownloadListBody({
    super.key,
    required this.controller,
    this.query = '',
    this.padding = const EdgeInsets.fromLTRB(12, 14, 12, 24),
    this.showPauseAll = true,
  });

  final DownloadManagerController controller;
  final String query;
  final EdgeInsetsGeometry padding;
  final bool showPauseAll;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller, DownloadCoordinator.shared]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = context.colors;
    final q = query.trim().toLowerCase();
    final slot = TdClient.shared.activeSlot;
    final managedActive = controller.activeDownloads;
    final managedRecent = controller.recentDownloads
        .where(
          (item) => !managedActive.any(
            (active) =>
                active.accountSlot == item.accountSlot &&
                active.fileId == item.fileId,
          ),
        )
        .toList();
    final managedKeys = <DownloadKey>{
      for (final item in [...managedActive, ...managedRecent])
        DownloadKey(item.accountSlot, item.fileId),
    };
    final coordinated = DownloadCoordinator.shared.recordsFor(slot);
    final active = [
      for (final item in managedActive)
        if (q.isEmpty || item.fileName.toLowerCase().contains(q)) item,
      for (final record in coordinated)
        if (!managedKeys.contains(record.key) &&
            record.historyVisible &&
            (record.transferState == DownloadTransferState.queued ||
                record.transferState == DownloadTransferState.downloading ||
                record.transferState == DownloadTransferState.paused ||
                record.transferState == DownloadTransferState.failed) &&
            (q.isEmpty || (record.fileName ?? '').toLowerCase().contains(q)))
          _itemFromRecord(record),
    ];
    final recent = [
      for (final item in managedRecent)
        if ((DownloadCoordinator.shared
                    .recordFor(item.fileId, accountSlot: item.accountSlot)
                    ?.historyVisible ??
                true) &&
            (q.isEmpty || item.fileName.toLowerCase().contains(q)))
          item,
      for (final record in coordinated)
        if (!managedKeys.contains(record.key) &&
            record.historyVisible &&
            (record.transferState == DownloadTransferState.completed ||
                record.offlineState == DownloadOfflineState.available ||
                record.exportState == DownloadExportState.awaitingExport ||
                record.exportState == DownloadExportState.exported) &&
            (q.isEmpty || (record.fileName ?? '').toLowerCase().contains(q)))
          _itemFromRecord(record),
    ];
    if (active.isEmpty && recent.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.downloadManagerEmpty),
          style: AppTextStyle.body(c.textTertiary),
        ),
      );
    }
    final items = [...active, ...recent];
    return ListView(
      padding: padding,
      children: [
        Row(
          children: [
            if (showPauseAll && active.isNotEmpty)
              _pauseAllButton(context, controller, active) ?? const SizedBox(),
            const Spacer(),
            if (recent.isNotEmpty) _clearRecentButton(context, controller),
          ],
        ),
        SettingsCard(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const InsetDivider(leadingInset: 16),
              if (i < active.length)
                DownloadActiveTile(
                  item: items[i],
                  onPause: () => _setPaused(controller, items[i]),
                  onRemove: () async {
                    final key = DownloadKey(
                      items[i].accountSlot,
                      items[i].fileId,
                    );
                    await DownloadCoordinator.shared.cancelTransfer(key);
                    if (context.mounted &&
                        controller.itemFor(
                              key.fileId,
                              accountSlot: key.accountSlot,
                            ) !=
                            null) {
                      showToast(
                        context,
                        AppStrings.t(AppStringKeys.downloadManagerClearFailed),
                      );
                    }
                  },
                )
              else if (items[i].nameOrigin == DownloadNameOrigin.legacy)
                _RecoverVisibleDownloadName(
                  key: ValueKey(
                    DownloadKey(items[i].accountSlot, items[i].fileId),
                  ),
                  downloadKey: DownloadKey(
                    items[i].accountSlot,
                    items[i].fileId,
                  ),
                  child: DownloadRecentTile(
                    item: items[i],
                    controller: controller,
                  ),
                )
              else
                DownloadRecentTile(item: items[i], controller: controller),
            ],
          ],
        ),
      ],
    );
  }

  Future<void> _setPaused(
    DownloadManagerController controller,
    DownloadItem item,
  ) {
    if (controller.itemFor(item.fileId, accountSlot: item.accountSlot) !=
        null) {
      return controller.setPaused(
        item.fileId,
        !item.isPaused,
        accountSlot: item.accountSlot,
      );
    }
    return DownloadCoordinator.shared.setTransferPaused(
      DownloadKey(item.accountSlot, item.fileId),
      !item.isPaused,
    );
  }

  DownloadItem _itemFromRecord(DownloadRecord record) => DownloadItem(
    accountSlot: record.key.accountSlot,
    fileId: record.key.fileId,
    originalFileName: record.originalFileName,
    nameOrigin: record.nameOrigin,
    fileName: record.fileName ?? 'File ${record.key.fileId}',
    downloaded: record.transferState == DownloadTransferState.completed
        ? record.total
        : 0,
    total: record.total,
    isActive: record.transferState == DownloadTransferState.downloading,
    isCompleted:
        record.transferState == DownloadTransferState.completed ||
        record.offlineState == DownloadOfflineState.available ||
        record.exportState == DownloadExportState.exported,
    isPaused: record.transferState == DownloadTransferState.paused,
    date: record.updatedAt ~/ 1000,
    localPath:
        record.offlinePath ??
        record.tdlibCachedPath ??
        (isDesktopPlatform ? record.exportedPath : null),
    mimeType: record.mimeType,
    chatId: record.chatId,
    messageId: record.messageId,
  );

  Widget _clearRecentButton(
    BuildContext context,
    DownloadManagerController controller,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final slot = TdClient.shared.activeSlot;
        final ok = await DownloadCoordinator.shared.clearRecentFor(slot);
        if (!ok && context.mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.downloadManagerClearFailed),
          );
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          AppStrings.t(AppStringKeys.downloadManagerClearRecent),
          style: AppTextStyle.footnote(context.colors.action),
        ),
      ),
    );
  }

  Widget? _pauseAllButton(
    BuildContext context,
    DownloadManagerController controller,
    List<DownloadItem> active,
  ) {
    final allPaused = active.every((e) => e.isPaused);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final slot = TdClient.shared.activeSlot;
        await controller.setAllPaused(!allPaused, accountSlot: slot);
        await DownloadCoordinator.shared.setAllContextlessPausedFor(
          slot,
          !allPaused,
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          AppStrings.t(
            allPaused
                ? AppStringKeys.downloadManagerResumeAll
                : AppStringKeys.downloadManagerPauseAll,
          ),
          style: AppTextStyle.footnote(context.colors.action),
        ),
      ),
    );
  }
}

class DownloadActiveTile extends StatelessWidget {
  const DownloadActiveTile({
    super.key,
    required this.item,
    required this.onPause,
    required this.onRemove,
  });

  final DownloadItem item;
  final VoidCallback onPause;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final progress = item.fraction;
    final record = DownloadCoordinator.shared.recordFor(
      item.fileId,
      accountSlot: item.accountSlot,
    );
    final failed = record?.transferState == DownloadTransferState.failed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(c.textPrimary),
                ),
              ),
              const SizedBox(width: 4),
              _textAction(
                c.action,
                AppStrings.t(
                  failed
                      ? AppStringKeys.resourceCatalogRetry
                      : item.isPaused
                      ? AppStringKeys.downloadManagerResume
                      : AppStringKeys.downloadManagerPause,
                ),
                failed ? () => unawaited(_retry(record!)) : onPause,
              ),
              _textAction(
                c.action,
                AppStrings.t(AppStringKeys.downloadManagerCancel),
                onRemove,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            failed
                ? AppStrings.t(AppStringKeys.downloadManagerTransferFailed)
                : item.isPaused
                ? '${AppStrings.t(AppStringKeys.downloadManagerPaused)} · ${downloadProgressLabel(item)}'
                : item.isQueued
                ? '${AppStrings.t(AppStringKeys.downloadManagerQueued)} · ${downloadProgressLabel(item)}'
                : downloadProgressLabel(item),
            style: AppTextStyle.caption(c.textTertiary),
          ),
          if (item.date > 0) ...[
            const SizedBox(height: 4),
            Text(
              DateText.listLabel(item.date),
              style: AppTextStyle.caption(c.textTertiary),
            ),
          ],
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: c.divider,
              valueColor: AlwaysStoppedAnimation(
                (item.isPaused || item.isQueued) ? c.textTertiary : c.action,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _textAction(Color color, String label, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(label, style: AppTextStyle.footnote(color)),
      ),
    );
  }

  Future<void> _retry(DownloadRecord record) async {
    if (record.requestedPurposes.contains(DownloadPurpose.offline)) {
      await DownloadCoordinator.shared.requestOffline(
        fileId: item.fileId,
        kind: record.kind,
        accountSlot: item.accountSlot,
        chatId: record.chatId,
        messageId: record.messageId,
        fileName: record.fileName,
        mimeType: record.mimeType,
        total: record.total,
      );
    } else {
      await DownloadCoordinator.shared.prepareExport(
        fileId: item.fileId,
        kind: record.kind,
        accountSlot: item.accountSlot,
        chatId: record.chatId,
        messageId: record.messageId,
        fileName: record.fileName,
        mimeType: record.mimeType,
        total: record.total,
      );
    }
  }
}

/// Completed download row — actions match SharedMedia「文件 → 已下载」/
/// [DocumentFileRow] done state.
class DownloadRecentTile extends StatelessWidget {
  const DownloadRecentTile({
    super.key,
    required this.item,
    required this.controller,
  });

  final DownloadItem item;
  final DownloadManagerController controller;

  bool get _canOpen =>
      item.isCompleted ||
      (item.localPath != null && item.localPath!.isNotEmpty);

  bool get _canOpenOriginal =>
      (item.chatId ?? 0) != 0 && (item.messageId ?? 0) != 0;

  Future<String?> _resolvePath() async {
    final exported = DownloadCoordinator.shared
        .recordFor(item.fileId, accountSlot: item.accountSlot)
        ?.exportedPath;
    if (isDesktopPlatform &&
        exported != null &&
        !exported.contains('://') &&
        await File(exported).exists()) {
      return exported;
    }
    return resolveExistingDownloadedPath(
      fileId: item.fileId,
      hintPath: item.localPath,
      accountSlot: item.accountSlot,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final link = c.action;
    final secondary = c.textTertiary;
    final size = formatDownloadBytes(
      item.total > 0 ? item.total : item.downloaded,
    );
    final record = DownloadCoordinator.shared.recordFor(
      item.fileId,
      accountSlot: item.accountSlot,
    );
    final status = [
      if (record?.offlineState == DownloadOfflineState.available)
        AppStrings.t(AppStringKeys.downloadManagerOffline),
      if (record?.exportState == DownloadExportState.exported)
        [
          AppStrings.t(AppStringKeys.downloadManagerSavedToDevice),
          if (record?.actualExportedFileName != null)
            record!.actualExportedFileName!,
        ].join(': '),
      if (record?.offlineState != DownloadOfflineState.available &&
          record?.exportState != DownloadExportState.exported)
        AppStrings.t(AppStringKeys.downloadManagerCached),
    ].join(' · ');

    return DesktopClickable.row(
      onTap: _canOpen ? () => unawaited(_safeOpen(context)) : null,
      onSecondaryTapDown: _canOpen && isDesktopPlatform
          ? (details) {
              final overlay =
                  Navigator.of(
                        context,
                        rootNavigator: true,
                      ).overlay!.context.findRenderObject()!
                      as RenderBox;
              final point = overlay.globalToLocal(details.globalPosition);
              unawaited(
                showGlassPopupMenu<void>(
                  context: context,
                  position: RelativeRect.fromSize(
                    point & Size.zero,
                    overlay.size,
                  ),
                  items: _downloadActions(context),
                ),
              );
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  const SizedBox(height: 4),
                  if (_canOpen)
                    _doneSubtitle(
                      size: '$size · $status',
                      secondary: secondary,
                      link: link,
                      onOpen: () => unawaited(_safeOpen(context)),
                      onReveal: isDesktopPlatform
                          ? () => unawaited(_safeReveal(context))
                          : null,
                    )
                  else
                    Text(size, style: AppTextStyle.caption(secondary)),
                ],
              ),
            ),
            if (item.date > 0) ...[
              const SizedBox(width: 8),
              Text(
                DateText.listLabel(item.date),
                style: AppTextStyle.caption(c.textTertiary),
              ),
            ],
            if (!_canOpen)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(_removeHistory(context)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    AppStrings.t(AppStringKeys.downloadManagerRemove),
                    style: AppTextStyle.footnote(c.textTertiary),
                  ),
                ),
              )
            else
              _overflowMenu(context, c),
          ],
        ),
      ),
    );
  }

  Widget _doneSubtitle({
    required String size,
    required Color secondary,
    required Color link,
    required VoidCallback onOpen,
    VoidCallback? onReveal,
  }) {
    final children = <InlineSpan>[
      TextSpan(text: '$size - '),
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onOpen,
          child: Text(
            documentDoneActionLabel(),
            style: AppTextStyle.footnote(link, weight: AppTextWeight.medium),
          ),
        ),
      ),
    ];
    if (onReveal != null) {
      children.addAll([
        TextSpan(text: ' · ', style: AppTextStyle.footnote(secondary)),
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onReveal,
            child: Text(
              documentRevealActionLabel(),
              style: AppTextStyle.footnote(link.withValues(alpha: 0.85)),
            ),
          ),
        ),
      ]);
    }
    return Text.rich(
      TextSpan(style: AppTextStyle.footnote(secondary), children: children),
    );
  }

  Widget _overflowMenu(BuildContext context, AppColors c) {
    return GlassPopupMenu<void>(
      trigger: AppIcon(
        HeroAppIcons.ellipsisVertical,
        size: 18,
        color: c.textTertiary,
      ),
      items: _downloadActions(context),
    );
  }

  List<Widget> _downloadActions(BuildContext context) {
    final coordinated = DownloadCoordinator.shared.recordFor(
      item.fileId,
      accountSlot: item.accountSlot,
    );
    return [
      glass.GlassMenuItem(
        title: AppStrings.t(AppStringKeys.fileDetailOpen),
        onTap: () => unawaited(_safeOpen(context)),
      ),
      if (isDesktopPlatform)
        glass.GlassMenuItem(
          title: AppStrings.t(AppStringKeys.fileDetailShowInFolder),
          onTap: () => unawaited(_safeReveal(context)),
        ),
      glass.GlassMenuItem(
        enabled: _canOpen,
        title: AppStrings.t(AppStringKeys.downloadManagerSaveToDevice),
        onTap: () => unawaited(_export(context)),
      ),
      if (isDesktopPlatform)
        glass.GlassMenuItem(
          enabled: _canOpen,
          title: AppStrings.t(AppStringKeys.downloadManagerSaveAs),
          onTap: () => unawaited(_export(context, chooseLocation: true)),
        ),
      const glass.GlassMenuDivider(),
      glass.GlassMenuItem(
        enabled: _canOpenOriginal,
        title: AppStrings.t(AppStringKeys.momentsOpenOriginalMessage),
        onTap: () => _openOriginal(context),
      ),
      const glass.GlassMenuDivider(),
      glass.GlassMenuItem(
        enabled: _canOpen,
        title: AppStrings.t(AppStringKeys.sharedMediaDeleteLocalCache),
        isDestructive: _canOpen,
        onTap: () => unawaited(_deleteCache(context)),
      ),
      if (coordinated?.offlineState == DownloadOfflineState.available) ...[
        const glass.GlassMenuDivider(),
        glass.GlassMenuItem(
          title: AppStrings.t(AppStringKeys.downloadManagerDeleteOffline),
          isDestructive: true,
          onTap: () => unawaited(_deleteOffline(context)),
        ),
      ],
      const glass.GlassMenuDivider(),
      glass.GlassMenuItem(
        title: AppStrings.t(AppStringKeys.downloadManagerRemove),
        onTap: () => unawaited(_removeHistory(context)),
      ),
    ];
  }

  Future<void> _removeHistory(BuildContext context) async {
    final ok = await DownloadCoordinator.shared.removeHistory(
      DownloadKey(item.accountSlot, item.fileId),
    );
    if (!ok && context.mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.downloadManagerClearFailed),
      );
    }
  }

  Future<void> _deleteOffline(BuildContext context) async {
    final confirmed = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.downloadManagerDeleteOffline),
      message: item.fileName,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!confirmed) return;
    await DownloadCoordinator.shared.deleteOfflineCopy(
      DownloadKey(item.accountSlot, item.fileId),
    );
  }

  Future<void> _safeOpen(BuildContext context) async {
    try {
      await _open(context);
    } catch (_) {
      if (context.mounted) {
        showToast(context, AppStrings.t(AppStringKeys.fileDetailOpenFailed));
      }
    }
  }

  Future<void> _safeReveal(BuildContext context) async {
    try {
      await _reveal(context);
    } catch (_) {
      if (context.mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.fileDetailShowInFolderFailed),
        );
      }
    }
  }

  Future<void> _open(BuildContext context) async {
    final path = await runWithOpenFileFeedback(context, _resolvePath);
    if (!context.mounted) return;
    if (path == null || path.isEmpty) {
      showToast(context, AppStrings.t(AppStringKeys.fileDetailFileMissing));
      await _markMissing();
      return;
    }
    final result = await openOrRevealDocument(
      context,
      path,
      fileName: item.fileName,
      mimeType: item.mimeType ?? inferMimeType(fileName: item.fileName),
    );
    if (!context.mounted) return;
    if (result.status == OpenLocalFileStatus.missing) {
      await _markMissing();
    }
  }

  Future<void> _reveal(BuildContext context) async {
    if (!isDesktopPlatform) return;
    final path = await runWithOpenFileFeedback(context, _resolvePath);
    if (!context.mounted) return;
    if (path == null || path.isEmpty) {
      showToast(context, AppStrings.t(AppStringKeys.fileDetailFileMissing));
      await _markMissing();
      return;
    }
    final ok = await revealDocumentInFolder(context, path);
    if (!ok) {
      final exists = await File(path).exists();
      if (!exists) await _markMissing();
    }
  }

  Future<void> _markMissing() async {
    TdFileCenter.shared.clearCachedPath(
      item.fileId,
      accountSlot: item.accountSlot,
    );
    await controller.remove(item.fileId, accountSlot: item.accountSlot);
    await DownloadCoordinator.shared.markCacheMissing(
      DownloadKey(item.accountSlot, item.fileId),
    );
  }

  void _openOriginal(BuildContext context) {
    if (!_canOpenOriginal) return;
    NavoRouter.openChatGlobally(
      NavoChatTarget(
        chatId: item.chatId!,
        title: item.fileName,
        messageId: item.messageId,
      ),
      accountSlot: item.accountSlot,
    );
  }

  Future<void> _deleteCache(BuildContext context) async {
    final deleted = await DownloadCoordinator.shared.deleteTdlibCache(
      DownloadKey(item.accountSlot, item.fileId),
    );
    if (context.mounted) {
      showToast(
        context,
        AppStrings.t(
          deleted
              ? AppStringKeys.sharedMediaCacheDeleted
              : AppStringKeys.sharedMediaCacheDeleteFailed,
        ),
      );
    }
  }

  Future<void> _export(
    BuildContext context, {
    bool chooseLocation = false,
  }) async {
    var record = DownloadCoordinator.shared.recordFor(
      item.fileId,
      accountSlot: item.accountSlot,
    );
    if (!item.isCompleted && context.mounted) {
      showToast(context, AppStringKeys.downloadManagerAdded);
    }
    final inferredMime =
        item.mimeType ??
        (record?.kind == DownloadMediaKind.video ? 'video/mp4' : null) ??
        (record?.kind == DownloadMediaKind.photo ? 'image/jpeg' : null) ??
        inferMimeType(fileName: item.fileName);
    record = await DownloadCoordinator.shared.prepareExport(
      fileId: item.fileId,
      kind: inferredMime?.startsWith('video/') == true
          ? DownloadMediaKind.video
          : inferredMime?.startsWith('image/') == true
          ? DownloadMediaKind.photo
          : inferredMime?.startsWith('audio/') == true
          ? DownloadMediaKind.audio
          : DownloadMediaKind.document,
      accountSlot: item.accountSlot,
      chatId: item.chatId,
      messageId: item.messageId,
      fileName: item.fileName,
      mimeType: inferredMime,
      total: item.total,
    );
    if (!context.mounted) return;
    final key = DownloadKey(item.accountSlot, item.fileId);
    final path = record.tdlibCachedPath;
    if (record.transferState != DownloadTransferState.completed ||
        path == null ||
        !await File(path).exists()) {
      if (context.mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.downloadManagerSaveFailed),
        );
      }
      return;
    }
    if (!await DownloadCoordinator.shared.beginExport(key)) return;
    if (!context.mounted) {
      await DownloadCoordinator.shared.markExportCancelled(key);
      return;
    }
    final isMedia =
        inferredMime?.startsWith('image/') == true ||
        inferredMime?.startsWith('video/') == true;
    if ((Platform.isIOS || Platform.isAndroid) && isMedia) {
      String? savedLocation;
      String? savedName;
      final error = await saveDownloadedMediaToGallery(
        path,
        video: inferredMime!.startsWith('video/'),
        fileName: record.fileName ?? item.fileName,
        onSaved: (location, name) {
          savedLocation = location;
          savedName = name;
        },
        mimeType: inferredMime,
      );
      if (error == null) {
        await DownloadCoordinator.shared.markExportCompleted(
          key,
          exportedPath: savedLocation,
          exportedFileName: savedName,
        );
        if (context.mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.downloadManagerSavedToDevice),
          );
        }
      } else {
        await DownloadCoordinator.shared.markExportFailed(key, error);
        if (context.mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.downloadManagerSaveFailed),
          );
        }
      }
      return;
    }
    final result = await exportLocalFile(
      context,
      path: path,
      fileName: record.fileName ?? item.fileName,
      mimeType: inferredMime,
      chooseLocation: chooseLocation,
    );
    if (result.status == ExportLocalFileStatus.cancelled) {
      await DownloadCoordinator.shared.markExportCancelled(key);
      return;
    }
    if (result.status == ExportLocalFileStatus.exported) {
      await DownloadCoordinator.shared.markExportCompleted(
        key,
        exportedPath: result.location,
        exportedFileName: result.fileName,
      );
      if (context.mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.downloadManagerSavedToDevice),
        );
      }
      return;
    }
    await DownloadCoordinator.shared.markExportFailed(
      key,
      result.message ?? result.status.name,
    );
    if (!context.mounted) return;
    showToast(context, AppStrings.t(AppStringKeys.downloadManagerSaveFailed));
  }
}

String downloadProgressLabel(DownloadItem item) {
  final done = formatDownloadBytes(item.downloaded);
  if (item.total <= 0) return done;
  return '$done / ${formatDownloadBytes(item.total)}';
}

String formatDownloadBytes(int bytes) {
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

class _RecoverVisibleDownloadName extends StatefulWidget {
  const _RecoverVisibleDownloadName({
    super.key,
    required this.downloadKey,
    required this.child,
  });
  final DownloadKey downloadKey;
  final Widget child;
  @override
  State<_RecoverVisibleDownloadName> createState() =>
      _RecoverVisibleDownloadNameState();
}

class _RecoverVisibleDownloadNameState
    extends State<_RecoverVisibleDownloadName> {
  ScrollPosition? _position;
  bool _scheduled = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _position?.removeListener(_check);
    _position = Scrollable.maybeOf(context)?.position;
    _position?.addListener(_check);
    _check();
  }

  @override
  void didUpdateWidget(covariant _RecoverVisibleDownloadName oldWidget) {
    super.didUpdateWidget(oldWidget);
    _check();
  }

  void _check() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      final position = _position;
      if (box is! RenderBox ||
          !box.hasSize ||
          position == null ||
          !position.hasPixels) {
        return;
      }
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null) return;
      final offset = viewport.getOffsetToReveal(box, 0).offset;
      if (offset < position.pixels + position.viewportDimension &&
          offset + box.size.height > position.pixels) {
        unawaited(
          DownloadCoordinator.shared.recoverDisplayName(widget.downloadKey),
        );
      }
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
