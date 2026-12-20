//
//  gallery_preview_page.dart
//
//  Full-screen in-gallery preview: swipe assets, toggle select, edit photos.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../components/app_icons.dart';
import '../../components/confirm_dialog.dart';
import '../../components/display_image.dart';
import '../../components/first_frame_image.dart';
import '../../components/navo_glass_components.dart';
import '../../theme/app_theme.dart';
import '../composer_local_media.dart';
import '../media_preview_policy.dart';
import '../selected_video_preview.dart';
import 'gallery_asset_thumbnail.dart';
import 'live_photo_player.dart';
import 'live_photo_service.dart';

/// Full-screen preview pushed from the in-app gallery grid.
///
/// Selection / edited-path mutations are reported to the parent via callbacks
/// so the grid stays in sync when this route is popped.
class GalleryPreviewPage extends StatefulWidget {
  const GalleryPreviewPage({
    super.key,
    required this.assets,
    required this.initialIndex,
    required this.selectedIds,
    required this.selected,
    required this.editedPaths,
    required this.maxSelect,
    required this.onToggleSelect,
    required this.onEdited,
    this.liveSession,
    this.additionalSelectedCount = 0,
    this.onSend,
    this.onLoadMore,
    this.onMaxSelectReached,
  });

  /// Shared list with the gallery grid (mutated in place when paging).
  final List<AssetEntity> assets;
  final int initialIndex;

  /// Live selection sets owned by the gallery page (mutated by [onToggleSelect]).
  final Set<String> selectedIds;
  final List<AssetEntity> selected;
  final Map<String, String> editedPaths;
  final int maxSelect;

  final void Function(AssetEntity asset) onToggleSelect;
  final void Function(String assetId, String path) onEdited;
  final LivePhotoSession? liveSession;
  final int additionalSelectedCount;
  final VoidCallback? onSend;
  final Future<void> Function()? onLoadMore;
  final VoidCallback? onMaxSelectReached;

  @override
  State<GalleryPreviewPage> createState() => _GalleryPreviewPageState();
}

class _GalleryPreviewPageState extends State<GalleryPreviewPage> {
  late final PageController _controller;
  late int _index;
  final Set<int> _retainedStillPages = {};
  bool _loadingMore = false;
  bool _editing = false;

  late final List<AssetEntity> _assets;
  AssetEntity get _current => _assets[_index];

  @override
  void initState() {
    super.initState();
    _assets = List.of(widget.assets);
    _index = widget.initialIndex.clamp(0, _assets.length - 1);
    _retainedStillPages.add(_index);
    _controller = PageController(initialPage: _index);
    widget.liveSession?.addListener(_liveChanged);
    _inspectCurrent();
  }

  void _inspectCurrent() {
    final session = widget.liveSession;
    if (session != null) {
      unawaited(session.inspect(LivePhotoSource(asset: _current)));
    }
  }

  void _liveChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.liveSession?.removeListener(_liveChanged);
    _controller.dispose();
    super.dispose();
  }

  int _selectionOrder(AssetEntity asset) {
    final i = widget.selected.indexWhere((e) => e.id == asset.id);
    return i < 0 ? 0 : i + 1;
  }

  void _toggle() {
    final asset = _current;
    final already = widget.selectedIds.contains(asset.id);
    if (!already && widget.selected.length >= widget.maxSelect) {
      widget.onMaxSelectReached?.call();
      return;
    }
    widget.onToggleSelect(asset);
    setState(() {});
  }

  Future<void> _edit() async {
    final asset = _current;
    if (asset.type != AssetType.image) return;
    final liveSource = LivePhotoSource(asset: asset);
    if (widget.liveSession?.isLive(liveSource) == true) {
      final confirmed = await confirmDialog(
        context,
        title: 'galleryLiveEditTitle',
        message: 'galleryLiveEditBody',
      );
      if (!confirmed || !mounted) return;
    }
    final existing = widget.editedPaths[asset.id];
    String? source = existing;
    if (source == null) {
      final file = await asset.file;
      source = file?.path;
    }
    if (source == null || source.isEmpty || !mounted) return;
    final editSource = source;
    setState(() => _editing = true);
    final result = await (() async {
      try {
        return await openImageEditor(
          context,
          editSource,
          includeCaption: false,
        );
      } finally {
        if (mounted) setState(() => _editing = false);
      }
    })();
    if (result == null || !mounted) return;
    widget.liveSession?.setEnabled(liveSource, false);
    widget.onEdited(asset.id, result.path);
    if (!widget.selectedIds.contains(asset.id)) {
      if (widget.selected.length < widget.maxSelect) {
        widget.onToggleSelect(asset);
      }
    }
    setState(() {});
  }

  Future<void> _maybeLoadMore(int pageIndex) async {
    if (widget.onLoadMore == null || _loadingMore) return;
    if (pageIndex < _assets.length - 3) return;
    _loadingMore = true;
    try {
      await widget.onLoadMore!();
    } finally {
      _loadingMore = false;
    }
    if (!mounted) return;
    if (widget.assets.length > _assets.length) {
      final ids = _assets.map((a) => a.id).toSet();
      _assets.addAll(widget.assets.where((a) => ids.add(a.id)));
      setState(() {});
    }
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(1, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final asset = _current;
    final selected = widget.selectedIds.contains(asset.id);
    final order = selected ? _selectionOrder(asset) : 0;
    final canEdit = asset.type == AssetType.image;
    final totalSelected =
        widget.selectedIds.length + widget.additionalSelectedCount;
    final source = LivePhotoSource(asset: asset);
    final isLive = widget.liveSession?.isLive(source) == true;
    final liveEnabled =
        widget.liveSession?.enabled(source) == true &&
        !widget.editedPaths.containsKey(asset.id);

    return Scaffold(
      backgroundColor: context.colors.background,
      body: ColoredBox(
        color: context.colors.background,
        child: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollEndNotification>(
              onNotification: (notification) {
                if (notification.depth == 0 && _retainedStillPages.length > 1) {
                  setState(() {
                    _retainedStillPages
                      ..clear()
                      ..add(_index);
                  });
                }
                return false;
              },
              child: PageView.builder(
                controller: _controller,
                itemCount: _assets.length,
                onPageChanged: (i) {
                  setState(() {
                    _index = i;
                    _retainedStillPages.add(i);
                  });
                  _inspectCurrent();
                  unawaited(_maybeLoadMore(i));
                },
                itemBuilder: (context, i) {
                  final a = _assets[i];
                  final edited = widget.editedPaths[a.id];
                  final still = _PreviewPage(
                    key: ValueKey(a.id),
                    retainStill: _retainedStillPages.contains(i),
                    asset: a,
                    active: i == _index,
                    editedPath: edited,
                    durationLabel: a.type == AssetType.video
                        ? _formatDuration(a.videoDuration)
                        : null,
                  );
                  if (!_editing &&
                      i == _index &&
                      widget.liveSession?.enabled(LivePhotoSource(asset: a)) ==
                          true &&
                      edited == null) {
                    return LivePhotoPlayer(
                      key: ValueKey('live:${a.id}'),
                      load: () =>
                          widget.liveSession!.video(LivePhotoSource(asset: a)),
                      placeholder: still,
                    );
                  }
                  return still;
                },
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: pageHeaderBar(
                child: Padding(
                  padding: EdgeInsets.only(top: top),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        NavoGlassIconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: AppIcon(
                            HeroAppIcons.xmark,
                            color: context.colors.textPrimary,
                          ),
                          tooltip: AppStrings.t(
                            AppStringKeys.countryPickerCancel,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            '${_index + 1} / ${_assets.length}',
                            textAlign: TextAlign.center,
                            style: AppTextStyle.callout(
                              context.colors.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                        ),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _toggle,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: _PreviewSelectionBadge(
                              selected: selected,
                              order: order,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (canEdit)
              Positioned(
                left: 0,
                right: 0,
                bottom: widget.onSend != null && totalSelected > 0
                    ? 68 + bottom
                    : 0,
                child: glassSurface(
                  semantic: GlassSemantic.control,
                  borderRadius: BorderRadius.zero,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                    child: Row(
                      children: [
                        if (isLive)
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TextButton.icon(
                                  onPressed:
                                      widget.editedPaths.containsKey(asset.id)
                                      ? null
                                      : () => widget.liveSession!.setEnabled(
                                          source,
                                          !liveEnabled,
                                        ),
                                  icon: Icon(
                                    liveEnabled
                                        ? Icons.motion_photos_on
                                        : Icons.motion_photos_off,
                                  ),
                                  label: Text(
                                    AppStrings.t(
                                      liveEnabled
                                          ? 'galleryLiveOn'
                                          : 'galleryLiveOff',
                                    ),
                                  ),
                                ),
                                Text(
                                  AppStrings.t('galleryLiveHint'),
                                  style: AppTextStyle.caption(
                                    context.colors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          const Spacer(),
                        TextButton.icon(
                          onPressed: () => unawaited(_edit()),
                          icon: AppIcon(
                            HeroAppIcons.pen,
                            color: context.colors.textPrimary,
                            size: 18,
                          ),
                          label: Text(
                            AppStrings.t(AppStringKeys.mediaSendEdit),
                            style: AppTextStyle.callout(
                              context.colors.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (widget.onSend != null && totalSelected > 0)
              Positioned(
                left: 16,
                right: 16,
                bottom: 12 + bottom,
                child: SafeArea(
                  top: false,
                  child: NavoGlassButton(
                    prominent: true,
                    onPressed: widget.onSend,
                    child: Text(
                      AppStrings.t(AppStringKeys.mediaSelectConfirmCount, {
                        'value1': totalSelected,
                      }),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PreviewPage extends StatefulWidget {
  const _PreviewPage({
    super.key,
    required this.retainStill,
    required this.asset,
    required this.active,
    this.editedPath,
    this.durationLabel,
  });

  final bool retainStill;
  final AssetEntity asset;
  final bool active;
  final String? editedPath;
  final String? durationLabel;

  @override
  State<_PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<_PreviewPage> {
  static const double _maxZoom = 4;

  File? _file;
  ImageProvider<Object>? _decodedProvider;
  (int, int)? _decodedBounds;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant _PreviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id ||
        oldWidget.editedPath != widget.editedPath) {
      _token += 1;
      _file = null;
      _releaseDecodedImage();
      if (widget.active) unawaited(_resolve());
      return;
    }
    if (oldWidget.active != widget.active) {
      if (widget.active && _file == null) {
        unawaited(_resolve());
      } else if (!widget.active) {
        _token += 1;
      }
    }
    if (!widget.retainStill && oldWidget.retainStill) {
      _file = null;
      _releaseDecodedImage();
    }
  }

  void _releaseDecodedImage() {
    final provider = _decodedProvider;
    _decodedProvider = null;
    _decodedBounds = null;
    if (provider != null) unawaited(provider.evict());
  }

  @override
  void dispose() {
    _token += 1;
    _releaseDecodedImage();
    super.dispose();
  }

  Future<void> _resolve() async {
    if (widget.asset.type == AssetType.video) return;
    final token = ++_token;
    final edited = widget.editedPath;
    if (edited != null && edited.isNotEmpty) {
      final f = File(edited);
      if (await f.exists()) {
        if (!mounted || token != _token) return;
        setState(() => _file = f);
        return;
      }
    }
    final file = await widget.asset.file;
    if (!mounted || token != _token) return;
    setState(() => _file = file);
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final isVideo = widget.asset.type == AssetType.video;

    Widget body;
    if (!isVideo) {
      final media = MediaQuery.of(context);
      final decodedWidth = (media.size.width * media.devicePixelRatio)
          .ceil()
          .clamp(1, 2048);
      // A width-only decode can retain a full-height long screenshot. Keep
      // enough vertical pixels for the largest supported zoom of this view.
      final decodedHeight = mediaPreviewDecodeHeight(
        media.size.height,
        media.devicePixelRatio,
        maxZoom: _maxZoom,
      );
      final bounds = (decodedWidth, decodedHeight);
      if (file != null && _decodedBounds != bounds) {
        _releaseDecodedImage();
        _decodedBounds = bounds;
        _decodedProvider = DisplayImageProvider(
          FileImage(file),
          width: decodedWidth,
          height: decodedHeight,
          fit: BoxFit.contain,
        );
      }
      body = InteractiveViewer(
        minScale: 1,
        maxScale: _maxZoom,
        child: SizedBox.expand(
          child: FirstFrameImage(
            image: _decodedProvider,
            mediaIdentity: (widget.asset.id, widget.editedPath),
            placeholder: GalleryAssetThumbnail(
              asset: widget.asset,
              size: 512,
              fit: BoxFit.contain,
            ),
          ),
        ),
      );
    } else {
      body = ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GalleryAssetThumbnail(asset: widget.asset, size: 800),
            Center(
              child: NavoGlassIconButton.media(
                size: 80,
                iconSize: 40,
                tooltip: AppStrings.t('musicPlayerPlay'),
                onPressed: widget.active
                    ? () {
                        final asset = widget.asset;
                        unawaited(
                          openSelectedVideoPreview(context, () => asset.file),
                        );
                      }
                    : null,
                icon: const AppIcon(
                  HeroAppIcons.play,
                  size: 40,
                  color: Colors.white,
                ),
              ),
            ),
            if (widget.durationLabel != null)
              Positioned(
                left: 16,
                bottom: 80,
                child: Text(
                  widget.durationLabel!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: AppTextSize.callout,
                    fontWeight: FontWeight.w600,
                    shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return body;
  }
}

class _PreviewSelectionBadge extends StatelessWidget {
  const _PreviewSelectionBadge({required this.selected, required this.order});

  final bool selected;
  final int order;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AppMotion.duration(context, const Duration(milliseconds: 120)),
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? context.colors.action
            : Colors.black.withValues(alpha: 0.35),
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
                fontSize: AppTextSize.footnote,
                fontWeight: FontWeight.w700,
              ),
            )
          : null,
    );
  }
}
