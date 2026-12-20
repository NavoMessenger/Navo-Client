//
//  in_app_gallery_page.dart
//
//  Telegram-style in-app photo/video gallery: album switcher, multi-select
//  grid, camera shortcut cell, limited-access banner, and confirm bar.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../app/performance_watchdog.dart';
import '../../components/app_icons.dart';
import '../../components/auto_pagination_trigger.dart';
import '../../components/desktop.dart';
import '../../components/navo_glass_components.dart';
import '../../components/toast.dart';
import '../../platform/permission_settings_guide.dart';
import '../../theme/app_theme.dart';
import 'gallery_asset_thumbnail.dart';
import 'gallery_permission.dart';
import 'gallery_preview_page.dart';
import 'live_photo_service.dart';
import 'live_photo_files.dart';
import 'local_live_photo_preview.dart';

/// Display name for an album, localizing the system "Recents" / isAll album.
String localizedAlbumName(AssetPathEntity album) {
  if (album.isAll) {
    return AppStrings.t(AppStringKeys.galleryAlbumRecents);
  }
  return album.name;
}

/// Result from [InAppGalleryPage].
sealed class InAppGalleryResult {
  const InAppGalleryResult();
}

class InAppGalleryCancelled extends InAppGalleryResult {
  const InAppGalleryCancelled();
}

class InAppGalleryCamera extends InAppGalleryResult {
  const InAppGalleryCamera();
}

class InAppGalleryPicked extends InAppGalleryResult {
  const InAppGalleryPicked(this.paths);
  final List<String> paths;
}

/// Full-screen gallery picker. Pop with an [InAppGalleryResult].
class InAppGalleryPage extends StatefulWidget {
  const InAppGalleryPage({
    super.key,
    required this.access,
    this.maxSelect = 100,
    this.showCameraCell = true,
    this.initialPaths = const [],
    this.localOnly = false,
  });

  final GalleryAccess access;
  final int maxSelect;
  final bool showCameraCell;
  final List<String> initialPaths;
  final bool localOnly;

  @override
  State<InAppGalleryPage> createState() => _InAppGalleryPageState();
}

class _InAppGalleryPageState extends State<InAppGalleryPage> {
  static const _pageSize = 80;
  final _live = LivePhotoSession();

  void _liveChanged() {
    if (mounted) setState(() {});
  }

  List<AssetPathEntity> _albums = const [];
  AssetPathEntity? _currentAlbum;
  final List<AssetEntity> _assets = [];
  final List<AssetEntity> _selected = [];
  final Set<String> _selectedIds = {};
  final Map<String, String> _editedPaths = {};

  /// Paths from the system Photo Picker under limited access (Android/iOS).
  /// These are not [AssetEntity]s but must still be sendable.
  final List<String> _extraLocalPaths = [];

  bool _loadingAlbums = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _loadMoreFailed = false;
  bool _exporting = false;
  bool _albumPickerOpen = false;
  bool _suppressChangeReload = false;
  late GalleryAccess _access;
  int _page = 0;
  int _albumGeneration = 0, _assetGeneration = 0, _exportGeneration = 0;
  int _exportedCount = 0;
  bool _previewOpen = false, _libraryDirty = false;
  final _transferredPaths = <String>{};
  Timer? _changeDebounce;

  @override
  void initState() {
    super.initState();
    _access = widget.access;
    _live.addListener(_liveChanged);
    _extraLocalPaths.addAll(widget.initialPaths);
    for (final path in _extraLocalPaths) {
      unawaited(_live.inspect(LivePhotoSource(path: path)));
    }
    if (widget.localOnly) {
      _loadingAlbums = false;
      _hasMore = false;
      return;
    }
    PhotoManager.addChangeCallback(_onPhotoLibraryChanged);
    unawaited(PhotoManager.startChangeNotify());
    unawaited(_loadAlbums());
  }

  @override
  void dispose() {
    for (final path in _editedPaths.values) {
      if (!_transferredPaths.contains(path))
        unawaited(LivePhotoFiles.release(path));
    }
    _live.removeListener(_liveChanged);
    ++_exportGeneration;
    _live.dispose();
    _changeDebounce?.cancel();
    if (!widget.localOnly) {
      PhotoManager.removeChangeCallback(_onPhotoLibraryChanged);
      unawaited(PhotoManager.stopChangeNotify());
    }
    super.dispose();
  }

  void _onPhotoLibraryChanged(MethodCall _) {
    if (_previewOpen) {
      _libraryDirty = true;
      return;
    }
    if (_suppressChangeReload || _exporting) return;
    _changeDebounce?.cancel();
    _changeDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted || _suppressChangeReload) return;
      unawaited(_loadAlbums());
    });
  }

  Future<void> _loadAlbums({bool clearSelection = false}) async {
    final generation = ++_albumGeneration;
    ++_assetGeneration;
    final previousAlbum = _currentAlbum?.id;
    setState(() {
      _loadingAlbums = true;
      _albums = const [];
      _currentAlbum = null;
      _loadingMore = false;
      if (clearSelection) {
        _editedPaths.clear();
        _selected.clear();
        _selectedIds.clear();
        _extraLocalPaths.clear();
      }
      _page = 0;
      _hasMore = true;
    });
    try {
      final paths = await PhotoManager.getAssetPathList(
        // PhotoKit's default is read in reverse library order by the plugin.
        // MediaStore has no default order: request newest additions first in
        // the native query, with a stable tie-breaker across page boundaries.
        filterOption: defaultTargetPlatform == TargetPlatform.android
            ? CustomFilter.sql(
                where: '',
                orderBy: [
                  OrderByItem.desc(CustomColumns.android.createDate),
                  OrderByItem.desc(CustomColumns.android.id),
                ],
              )
            : null,
      );
      if (!mounted || generation != _albumGeneration) return;
      setState(() {
        _albums = paths;
        _currentAlbum =
            paths.where((path) => path.id == previousAlbum).firstOrNull ??
            paths.firstOrNull;
        _loadingAlbums = false;
      });
      if (_currentAlbum != null) {
        await _loadAssets(reset: true);
      }
    } catch (_) {
      if (!mounted || generation != _albumGeneration) return;
      setState(() => _loadingAlbums = false);
    }
  }

  Future<void> _loadAssets({bool reset = false}) async {
    final album = _currentAlbum;
    if (album == null || (!reset && _loadingMore)) return;
    if (reset) {
      ++_assetGeneration;
      setState(() {
        _assets.clear();
        _loadingMore = false;
        _page = 0;
        _hasMore = true;
        _loadMoreFailed = false;
      });
    }
    if (!_hasMore) return;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    final generation = _assetGeneration;
    final page = _page;
    try {
      final batch = await album.getAssetListPaged(page: page, size: _pageSize);
      if (!mounted ||
          generation != _assetGeneration ||
          album.id != _currentAlbum?.id)
        return;
      setState(() {
        final known = {for (final asset in _assets) asset.id};
        final unique = [
          for (final asset in batch)
            if (known.add(asset.id)) asset,
        ];
        _assets.addAll(unique);
        _page += 1;
        _hasMore = batch.length >= _pageSize;
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted ||
          generation != _assetGeneration ||
          album.id != _currentAlbum?.id)
        return;
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  Future<void> _selectAlbum(AssetPathEntity album) async {
    if (_exporting) return;
    setState(() {
      _currentAlbum = album;
      _albumPickerOpen = false;
    });
    await _loadAssets(reset: true);
  }

  void _toggleSelect(AssetEntity asset) {
    if (_exporting) return;
    final id = asset.id;
    if (_selectedIds.contains(id)) {
      setState(() {
        _selectedIds.remove(id);
        _selected.removeWhere((e) => e.id == id);
      });
      return;
    }
    if (_totalSelectedCount >= widget.maxSelect) {
      _showMaxSelectToast();
      return;
    }
    setState(() {
      _selectedIds.add(id);
      _selected.add(asset);
    });
  }

  void _showMaxSelectToast() {
    showToastOverlay(
      Overlay.of(context),
      AppStrings.t(AppStringKeys.galleryMaxSelected, {
        'value1': widget.maxSelect,
      }),
    );
  }

  int _selectionIndex(AssetEntity asset) {
    final i = _selected.indexWhere((e) => e.id == asset.id);
    return i < 0 ? 0 : i + 1;
  }

  Future<void> _openPreview(int assetIndex) async {
    if (_exporting || assetIndex < 0 || assetIndex >= _assets.length) return;
    var send = false;
    _previewOpen = true;
    await NavoRouter.pushPage<void>(
      context,
      GalleryPreviewPage(
        liveSession: _live,
        additionalSelectedCount: _extraLocalPaths.length,
        assets: _assets,
        initialIndex: assetIndex,
        selectedIds: _selectedIds,
        selected: _selected,
        editedPaths: _editedPaths,
        maxSelect: widget.maxSelect - _extraLocalPaths.length,
        onToggleSelect: _toggleSelect,
        onEdited: (id, path) {
          final previous = _editedPaths[id];
          if (previous != null && previous != path)
            unawaited(LivePhotoFiles.release(previous));
          setState(() => _editedPaths[id] = path);
        },
        onSend: () {
          send = true;
          Navigator.of(context).pop();
        },
        onLoadMore: _loadAssets,
        onMaxSelectReached: _showMaxSelectToast,
      ),
    );
    _previewOpen = false;
    if (mounted) {
      setState(() {});
      if (send) {
        await _confirm();
      } else if (_libraryDirty) {
        _libraryDirty = false;
        await _loadAlbums();
      }
    }
  }

  int get _totalSelectedCount => _selected.length + _extraLocalPaths.length;

  Future<void> _confirm() async {
    if (_totalSelectedCount == 0 || _exporting) return;
    final generation = ++_exportGeneration;
    setState(() {
      _exporting = true;
      _exportedCount = 0;
    });
    PerformanceWatchdog.shared.markComposerInteraction(
      ComposerInteraction.galleryExport,
    );
    final paths = <String>[];
    try {
      final selected = List<AssetEntity>.of(_selected);
      final extraPaths = List<String>.of(_extraLocalPaths);
      final editedPaths = Map<String, String>.of(_editedPaths);
      for (var offset = 0; offset < selected.length; offset += 3) {
        final batch = selected.skip(offset).take(3);
        final resolved = await Future.wait(
          batch.map((asset) async {
            try {
              final edited = editedPaths[asset.id];
              final file = edited != null && edited.isNotEmpty
                  ? File(edited)
                  : _live.enabled(LivePhotoSource(asset: asset))
                  ? await _live.video(LivePhotoSource(asset: asset))
                  : await asset.file ?? await asset.originFile;
              if (file == null || !await file.exists()) return null;
              return file.path;
            } catch (_) {
              return null;
            }
          }),
        );
        if (!mounted || generation != _exportGeneration) return;
        setState(() => _exportedCount += resolved.whereType<String>().length);
        if (resolved.any((path) => path == null)) {
          throw StateError('Export failed');
        }
        paths.addAll(resolved.whereType<String>());
      }
      for (final extra in extraPaths) {
        if (!mounted || generation != _exportGeneration) return;
        try {
          if (extra.isEmpty || !await File(extra).exists()) {
            throw StateError('Missing photo');
          }
          final source = LivePhotoSource(path: extra);
          paths.add(
            _live.enabled(source) ? (await _live.video(source)).path : extra,
          );
        } catch (_) {
          rethrow;
        }
      }
    } catch (_) {
      paths.clear();
    }
    if (!mounted || generation != _exportGeneration) return;
    setState(() => _exporting = false);
    if (paths.isEmpty) {
      showToast(context, 'galleryLiveExportFailed');
      return;
    }
    _transferredPaths.addAll(paths);
    _live.transfer(paths);
    PerformanceWatchdog.shared.markComposerInteraction(
      ComposerInteraction.galleryExport,
    );
    Navigator.of(context).pop(InAppGalleryPicked(paths));
  }

  /// Expand the limited grant via the OS limited-library UI, then reload.
  Future<void> _manageLimited() async {
    if (_exporting) return;
    _suppressChangeReload = true;
    try {
      await presentLimitedGalleryPicker();
      if (!mounted) return;
      await PhotoManager.clearFileCache();
      // Give MediaStore a beat after Android's limited picker returns.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final access = await checkGalleryAccess();
      if (!mounted) return;
      setState(() => _access = access);
      await _loadAlbums(clearSelection: true);
    } finally {
      _suppressChangeReload = false;
    }
  }

  /// System Photo Picker — works under Android partial access without needing
  /// the in-app MediaStore grant to expand. Also a reliable iOS fallback.
  Future<void> _addPhotosViaSystemPicker() async {
    if (_exporting) return;
    final remaining = widget.maxSelect - _totalSelectedCount;
    if (remaining <= 0) {
      _showMaxSelectToast();
      return;
    }
    try {
      final media = await ImagePicker().pickMultipleMedia();
      if (!mounted || media.isEmpty) return;
      final added = <String>[];
      for (final x in media) {
        if (added.length >= remaining) break;
        final path = x.path;
        if (path.isEmpty) continue;
        if (_extraLocalPaths.contains(path)) continue;
        if (!await File(path).exists()) continue;
        added.add(path);
      }
      if (!mounted || added.isEmpty) return;
      setState(() => _extraLocalPaths.addAll(added));
      for (final path in added) {
        unawaited(_live.inspect(LivePhotoSource(path: path)));
      }
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.galleryExportFailed);
    }
  }

  Future<void> _openSettingsForFullAccess() async {
    if (_exporting) return;
    await PermissionSettingsGuide.show(
      context,
      DevicePermission.photos,
      openSettings: openGalleryAppSettings,
      onReturn: () async {
        if (!mounted) return;
        final access = await checkGalleryAccess();
        if (!mounted) return;
        setState(() => _access = access);
        if (galleryAccessIsUsable(access)) {
          await PhotoManager.clearFileCache();
          await _loadAlbums(clearSelection: true);
        }
      },
    );
  }

  void _popCancelled() {
    ++_exportGeneration;
    _live.cancelExports();
    Navigator.of(context).pop(const InAppGalleryCancelled());
  }

  void _popCamera() {
    if (_exporting) return;
    Navigator.of(context).pop(const InAppGalleryCamera());
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(1, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _popCancelled();
      },
      child: Scaffold(
        backgroundColor: c.background,
        body: ColoredBox(
          color: c.background,
          child: NavoFixedChrome(
            header: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildHeader(c),
                if (_access == GalleryAccess.limited) _buildLimitedBanner(c),
              ],
            ),
            body: _buildBody(
              c,
              EdgeInsets.only(
                bottom: _selected.isEmpty && _extraLocalPaths.isEmpty
                    ? MediaQuery.paddingOf(context).bottom
                    : 0,
              ),
            ),
            footer: _selected.isNotEmpty || _extraLocalPaths.isNotEmpty
                ? _buildBottomBar(c)
                : null,
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(AppColors c) {
    final albumName = _currentAlbum != null
        ? localizedAlbumName(_currentAlbum!)
        : AppStrings.t(AppStringKeys.galleryTitle);
    final top = MediaQuery.paddingOf(context).top;
    return pageHeaderBar(
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              NavoGlassIconButton(
                onPressed: _popCancelled,
                icon: AppIcon(HeroAppIcons.xmark, color: c.textPrimary),
                tooltip: AppStrings.t(AppStringKeys.countryPickerCancel),
              ),
              Expanded(
                child: InkWell(
                  onTap: _albums.length <= 1
                      ? null
                      : () => setState(
                          () => _albumPickerOpen = !_albumPickerOpen,
                        ),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            albumName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.title(
                              c.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                        ),
                        if (_albums.length > 1) ...[
                          const SizedBox(width: 4),
                          AppIcon(
                            _albumPickerOpen
                                ? HeroAppIcons.chevronUp
                                : HeroAppIcons.chevronDown,
                            size: 16,
                            color: c.textSecondary,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLimitedBanner(AppColors c) {
    return Material(
      color: c.groupedBackground,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Primary: system Photo Picker — reliable on Android partial access.
          InkWell(
            onTap: () => unawaited(_addPhotosViaSystemPicker()),
            borderRadius: DesktopRowStyle.borderRadius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  AppIcon(
                    HeroAppIcons.images,
                    size: 18,
                    color: context.colors.action,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppStrings.t(AppStringKeys.galleryAddPhotos),
                      style: AppTextStyle.callout(context.colors.action),
                    ),
                  ),
                  if (_extraLocalPaths.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        '+${_extraLocalPaths.length}',
                        style: AppTextStyle.caption(context.colors.action),
                      ),
                    ),
                  AppIcon(
                    HeroAppIcons.next(context),
                    size: 16,
                    color: c.textTertiary,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: AppMetric.divider, color: c.divider),
          InkWell(
            onTap: () => unawaited(_manageLimited()),
            borderRadius: DesktopRowStyle.borderRadius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  AppIcon(
                    HeroAppIcons.images,
                    size: 18,
                    color: context.colors.action,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppStrings.t(AppStringKeys.galleryManageSelected),
                      style: AppTextStyle.callout(context.colors.action),
                    ),
                  ),
                  AppIcon(
                    HeroAppIcons.next(context),
                    size: 16,
                    color: c.textTertiary,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: AppMetric.divider, color: c.divider),
          InkWell(
            onTap: () => unawaited(_openSettingsForFullAccess()),
            borderRadius: DesktopRowStyle.borderRadius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  AppIcon(
                    HeroAppIcons.gear,
                    size: 18,
                    color: context.colors.action,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppStrings.t(AppStringKeys.galleryUpgradeAccess),
                      style: AppTextStyle.callout(context.colors.action),
                    ),
                  ),
                  AppIcon(
                    HeroAppIcons.next(context),
                    size: 16,
                    color: c.textTertiary,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(AppColors c, EdgeInsets insets) {
    if (_loadingAlbums) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: context.colors.action,
        ),
      );
    }
    if (_albumPickerOpen) {
      return _buildAlbumList(c, insets);
    }
    if (_assets.isEmpty && _extraLocalPaths.isEmpty && !_loadingMore) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(HeroAppIcons.images, size: 40, color: c.textTertiary),
              const SizedBox(height: 12),
              Text(
                AppStrings.t(AppStringKeys.galleryEmpty),
                textAlign: TextAlign.center,
                style: AppTextStyle.body(c.textSecondary),
              ),
              if (_access == GalleryAccess.limited) ...[
                const SizedBox(height: 16),
                NavoGlassButton(
                  prominent: true,
                  onPressed: () => unawaited(_addPhotosViaSystemPicker()),
                  child: Text(AppStrings.t(AppStringKeys.galleryAddPhotos)),
                ),
                TextButton(
                  onPressed: () => unawaited(_manageLimited()),
                  child: Text(
                    AppStrings.t(AppStringKeys.galleryManageSelected),
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(_openSettingsForFullAccess()),
                  child: Text(AppStrings.t(AppStringKeys.galleryUpgradeAccess)),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return _buildGrid(c, insets);
  }

  Widget _buildAlbumList(AppColors c, EdgeInsets insets) {
    return ListView.separated(
      padding: insets,
      itemCount: _albums.length,
      separatorBuilder: (_, _) =>
          Divider(height: AppMetric.divider, color: c.divider),
      itemBuilder: (context, index) {
        final album = _albums[index];
        final selected = album.id == _currentAlbum?.id;
        return Material(
          color: Colors.transparent,
          child: ListTile(
            title: Text(
              localizedAlbumName(album),
              style: AppTextStyle.body(
                c.textPrimary,
                weight: selected
                    ? AppTextWeight.semibold
                    : AppTextWeight.regular,
              ),
            ),
            trailing: selected
                ? AppIcon(
                    HeroAppIcons.check,
                    color: context.colors.action,
                    size: 18,
                  )
                : null,
            onTap: () => unawaited(_selectAlbum(album)),
          ),
        );
      },
    );
  }

  Widget _buildGrid(AppColors c, EdgeInsets insets) {
    final cameraOffset = widget.showCameraCell ? 1 : 0;
    final count =
        _assets.length +
        _extraLocalPaths.length +
        cameraOffset +
        ((_hasMore || _loadingMore || _loadMoreFailed) ? 1 : 0);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (!_loadMoreFailed &&
            n.metrics.pixels >= n.metrics.maxScrollExtent - 400) {
          unawaited(_loadAssets());
        }
        return false;
      },
      child: GridView.builder(
        padding: insets + const EdgeInsets.all(1),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 138,
          mainAxisSpacing: 1,
          crossAxisSpacing: 1,
        ),
        itemCount: count,
        itemBuilder: (context, index) {
          if (widget.showCameraCell && index == 0) {
            return _CameraCell(onTap: _popCamera, colors: c);
          }
          final assetIndex = index - cameraOffset;
          if (assetIndex >= _assets.length &&
              assetIndex < _assets.length + _extraLocalPaths.length) {
            final path = _extraLocalPaths[assetIndex - _assets.length];
            final source = LivePhotoSource(path: path);
            return DesktopClickable(
              onTap: _exporting
                  ? null
                  : () => NavoRouter.pushPage<void>(
                      context,
                      LocalLivePhotoPreview(
                        source: source,
                        session: _live,
                        onRemove: () {
                          setState(() => _extraLocalPaths.remove(path));
                        },
                      ),
                    ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.file(
                    File(path),
                    fit: BoxFit.cover,
                    cacheWidth: 300,
                    errorBuilder: (_, error, stack) =>
                        const Icon(NavoGlyph.image),
                  ),
                  const Positioned(
                    top: 8,
                    right: 8,
                    child: Icon(NavoGlyph.circleCheck, color: Colors.white),
                  ),
                  if (_live.isLive(source))
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Text(
                        AppStrings.t('galleryLiveBadge'),
                        style: const TextStyle(
                          color: Colors.white,
                          backgroundColor: Colors.black54,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }
          if (assetIndex >= _assets.length + _extraLocalPaths.length) {
            return AutoPaginationTrigger(
              hasMore: _hasMore,
              loading: _loadingMore,
              failed: _loadMoreFailed,
              pageKey: _page,
              onLoadMore: _loadAssets,
              onRetry: () => unawaited(_loadAssets()),
            );
          }
          final asset = _assets[assetIndex];
          if (asset.type == AssetType.image) {
            unawaited(_live.inspect(LivePhotoSource(asset: asset)));
          }
          final selected = _selectedIds.contains(asset.id);
          final order = selected ? _selectionIndex(asset) : 0;
          return _AssetCell(
            key: ValueKey(asset.id),
            asset: asset,
            selected: selected,
            order: order,
            live: _live.isLive(LivePhotoSource(asset: asset)),
            durationLabel: asset.type == AssetType.video
                ? _formatDuration(asset.videoDuration)
                : null,
            onTap: () => unawaited(_openPreview(assetIndex)),
            onToggleSelect: () => _toggleSelect(asset),
          );
        },
      ),
    );
  }

  Widget _buildBottomBar(AppColors c) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final count = _totalSelectedCount;
    final label = _exporting
        ? AppStrings.t('mediaPreparingCount', {
            'value1': _exportedCount,
            'value2': _totalSelectedCount,
          })
        : AppStrings.t(AppStringKeys.mediaSelectConfirmCount, {
            'value1': count,
          });
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 4, 12, 8 + bottom),
      child: glassSurface(
        semantic: GlassSemantic.control,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _exporting
                    ? label
                    : AppStrings.t(AppStringKeys.gallerySelectedCount, {
                        'value1': count,
                      }),
                style: AppTextStyle.callout(c.textSecondary),
              ),
            ),
            if (_exporting)
              TextButton(
                onPressed: _popCancelled,
                child: Text(AppStrings.t('mediaTaskCancel')),
              ),
            NavoGlassButton(
              prominent: true,
              onPressed: _exporting ? null : _confirm,
              child: _exporting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(label),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraCell extends StatelessWidget {
  const _CameraCell({required this.onTap, required this.colors});

  final VoidCallback onTap;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: colors.groupedBackground,
      child: InkWell(
        onTap: onTap,
        child: Center(
          child: AppIcon(
            HeroAppIcons.camera,
            size: 28,
            color: colors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _AssetCell extends StatelessWidget {
  const _AssetCell({
    super.key,
    required this.asset,
    required this.selected,
    required this.order,
    required this.onTap,
    required this.onToggleSelect,
    this.durationLabel,
    this.live = false,
  });

  final bool live;
  final AssetEntity asset;
  final bool selected;
  final int order;
  final VoidCallback onTap;
  final VoidCallback onToggleSelect;
  final String? durationLabel;

  @override
  Widget build(BuildContext context) {
    return DesktopClickable(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GalleryAssetThumbnail(asset: asset),
          if (selected) ColoredBox(color: Colors.black.withValues(alpha: 0.28)),
          Positioned(
            top: 0,
            right: 0,
            child: Semantics(
              selected: selected,
              child: DesktopClickable(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                onTap: onToggleSelect,
                child: SizedBox.square(
                  dimension: 44,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: _SelectionBadge(selected: selected, order: order),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (live)
            Positioned(
              left: 6,
              bottom: 6,
              child: Text(
                AppStrings.t('galleryLiveBadge'),
                style: const TextStyle(
                  color: Colors.white,
                  backgroundColor: Colors.black54,
                  fontSize: 11,
                ),
              ),
            ),
          if (durationLabel != null)
            Positioned(
              left: 6,
              bottom: 6,
              child: Text(
                durationLabel!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SelectionBadge extends StatelessWidget {
  const _SelectionBadge({required this.selected, required this.order});

  final bool selected;
  final int order;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AppMotion.duration(context, const Duration(milliseconds: 120)),
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? context.colors.action
            : Colors.black.withValues(alpha: 0.25),
        border: Border.all(
          color: selected ? context.colors.onAction : Colors.white,
          width: 1.5,
        ),
      ),
      child: selected
          ? Text(
              '$order',
              style: TextStyle(
                color: context.colors.onAction,
                fontSize: AppTextSize.caption,
                fontWeight: FontWeight.w700,
              ),
            )
          : null,
    );
  }
}
