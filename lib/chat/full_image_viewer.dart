import 'dart:async';
import 'dart:convert';
//
//  full_image_viewer.dart
//
//  Fullscreen image gallery. Pinch / double-tap to zoom, drag to pan when
//  zoomed; at fit-scale swipe down to dismiss and left/right to page across the
//  chat's images. Profile albums may mix stills with animatedChatPhoto pages
//  (muted looping MPEG4). Desktop: Esc closes, arrow keys page, scroll zooms.
//  Port of the Swift `FullImageViewer`.
//

import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:video_player/video_player.dart';

import 'package:wakelock_plus/wakelock_plus.dart';
import '../ads/ad_audio_guard.dart';
import '../ads/video_interstitial_controller.dart';
import '../call/call_session_coordinator.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/first_frame_image.dart';
import '../components/media_loading_backdrop.dart';

import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../desktop_aux/desktop_aux_window_protocol.dart';
import '../media/media_session_coordinator.dart';
import '../platform/navo_clipboard.dart';
import '../platform/permission_settings_guide.dart';
import '../plus/plus_ad_prompt.dart';
import '../settings/download_coordinator.dart';
import '../settings/download_manager_controller.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_reports.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import '../theme/navo_motion.dart';
import 'inline_animation_view.dart';
import 'media_save.dart';
import 'video_player_view.dart' show TdVideoStreamServer;

/// 媒体组预览滑过该数量后展示插屏（进入相册不立即弹）。
const int mediaAlbumAdAfterItems = 4;

class FullImageViewer extends StatefulWidget
    implements DesktopAuxMediaLaunchable {
  const FullImageViewer({
    super.key,
    required this.items,
    this.animations,
    this.videos,
    this.messages,
    this.startIndex = 0,
    this.enableAds = false,
  }) : assert(
         animations == null || animations.length == items.length,
         'animations must match items length',
       ),
       assert(
         videos == null || videos.length == items.length,
         'videos must match items length',
       ),
       assert(
         messages == null || messages.length == items.length,
         'messages must match items length',
       );

  /// Profile-photo gallery: still + optional animatedChatPhoto per page.
  FullImageViewer.profilePhotos({
    super.key,
    required List<ProfilePhotoItem> photos,
    this.startIndex = 0,
    this.enableAds = false,
  }) : items = photos.map((e) => e.image).toList(),
       animations = photos.map((e) => e.animation).toList(),
       videos = null,
       messages = null;

  final List<TdFileRef> items;

  /// Parallel to [items]; non-null entries play as muted looping video.
  final List<TdFileRef?>? animations;

  /// Parallel to [items]; non-null entries are chat video pages (inline
  /// tap-to-play). [items] entries for these pages hold the video thumbnail.
  final List<MediaViewerVideo?>? videos;
  final List<ChatMessage?>? messages;
  final int startIndex;

  /// When true, opening this album shows a session-capped interstitial ad
  /// (chat media albums). Profile galleries / single images pass false.
  final bool enableAds;

  @override
  DesktopMediaOpenRequest desktopMediaRequest() {
    final entries = <DesktopMediaItem>[];
    for (var index = 0; index < items.length; index++) {
      final video = videos != null && index < videos!.length
          ? videos![index]
          : null;
      final animation = animations != null && index < animations!.length
          ? animations![index]
          : null;
      final message = messages != null && index < messages!.length
          ? messages![index]
          : video?.message;
      final forwardMessageIds = _forwardMessageIdsFor(message);
      final image = items[index];
      final thumbnail = image.thumbnail;
      final miniThumbnailBase64 = image.miniThumb == null
          ? null
          : base64Encode(image.miniThumb!);
      final thumbnailLocalPath = thumbnail?.localIsCompleted == true
          ? thumbnail?.localPath
          : image.localIsCompleted
          ? image.localPath
          : null;
      if (video != null) {
        final thumbnailFileId =
            thumbnail?.id ?? (image.id > 0 ? image.id : null);
        entries.add(
          DesktopMediaItem(
            kind: DesktopMediaKind.video,
            fileId: video.file.id,
            thumbnailFileId: thumbnailFileId,
            miniThumbnailBase64: miniThumbnailBase64,
            thumbnailLocalPath: thumbnailLocalPath,
            looping: false,
            messageId: video.message.id,
            canSave: message?.product?.canSave ?? true,
            forwardMessageIds: forwardMessageIds,
            sourceChatId: video.message.chatId,
          ),
        );
      } else if (animation != null) {
        entries.add(
          DesktopMediaItem(
            kind: DesktopMediaKind.video,
            fileId: animation.id,
            thumbnailFileId: thumbnail?.id ?? image.id,
            miniThumbnailBase64: miniThumbnailBase64,
            thumbnailLocalPath: thumbnailLocalPath,
            looping: true,
            muted: true,
            messageId: message?.id,
            canSave: message?.product?.canSave ?? true,
            forwardMessageIds: forwardMessageIds,
            sourceChatId: message?.chatId,
          ),
        );
      } else {
        entries.add(
          DesktopMediaItem(
            kind: DesktopMediaKind.image,
            fileId: image.id,
            thumbnailFileId: thumbnail?.id,
            miniThumbnailBase64: miniThumbnailBase64,
            thumbnailLocalPath: thumbnailLocalPath,
            messageId: message?.id,
            canSave: message?.product?.canSave ?? true,
            forwardMessageIds: forwardMessageIds,
            sourceChatId: message?.chatId,
          ),
        );
      }
    }
    return DesktopMediaOpenRequest(items: entries, startIndex: startIndex);
  }

  List<int> _forwardMessageIdsFor(ChatMessage? message) {
    if (message == null || message.id == 0) return const [];
    final albumId = message.mediaAlbumId;
    if (albumId == 0 || !message.isAlbumMedia || messages == null) {
      return [message.id];
    }
    final ids = <int>{};
    for (final candidate in messages!) {
      if (candidate != null &&
          candidate.mediaAlbumId == albumId &&
          candidate.isAlbumMedia &&
          candidate.id != 0) {
        ids.add(candidate.id);
      }
    }
    if (ids.isEmpty) ids.add(message.id);
    final ordered = ids.toList()..sort();
    return ordered;
  }

  @override
  State<FullImageViewer> createState() => _FullImageViewerState();
}

/// A playable entry in the mixed photo/video viewer. Videos sent as generic
/// documents have no [ChatMessage.video], but must still appear and play in
/// the same filmstrip when they provide a thumbnail.
class MediaViewerVideo {
  const MediaViewerVideo({required this.message, required this.file});

  final ChatMessage message;
  final TdFileRef file;
}

MediaViewerVideo? mediaViewerVideoFor(ChatMessage message) {
  final video = message.video;
  if (video != null && !message.isAnimation) {
    return MediaViewerVideo(message: message, file: video);
  }
  final document = message.document;
  final file = document?.file;
  if (document?.looksLikeVideo == true && file != null) {
    return MediaViewerVideo(message: message, file: file);
  }
  return null;
}

/// A stable, parallel photo/video sequence for chat media viewers.
///
/// A playable video is admitted even when TDLib did not provide a thumbnail.
/// In that case an id-zero image reference acts only as a non-downloadable
/// poster placeholder; the actual video file remains in [videos].
class MediaViewerSequence {
  const MediaViewerSequence({
    required this.items,
    required this.videos,
    required this.animations,
    required this.messages,
    required this.startIndex,
  });

  factory MediaViewerSequence.fromMessages(
    Iterable<ChatMessage> candidates, {
    required ChatMessage selected,
    TdFileRef? selectedImage,
  }) {
    final items = <TdFileRef>[];
    final videos = <MediaViewerVideo?>[];
    final animations = <TdFileRef?>[];
    final messages = <ChatMessage?>[];
    var startIndex = -1;

    for (final message in candidates) {
      final selectedMessage =
          message.chatId == selected.chatId && message.id == selected.id;
      final product = message.product;
      if (product != null && !product.locked) {
        for (final media in product.media) {
          final video = media.video;
          final file = video ?? media.image;
          if (file == null || file.id <= 0) continue;
          if (selectedMessage &&
              (selectedImage == null
                  ? startIndex < 0
                  : identical(file, selectedImage))) {
            startIndex = items.length;
          }
          items.add(media.image ?? TdFileRef(id: 0));
          videos.add(
            video == null
                ? null
                : MediaViewerVideo(message: message, file: video),
          );
          animations.add(null);
          messages.add(message);
        }
      }
      // Rich-message photos retain the owning message for forwarding, captions
      // and message navigation, but each file is a separate gallery page.
      for (final block in message.richBlocks) {
        final image = block.photo?.image;
        if (image == null) continue;
        if (selectedMessage &&
            (selectedImage != null
                ? image.id == selectedImage.id
                : startIndex < 0)) {
          startIndex = items.length;
        }
        items.add(image);
        videos.add(null);
        animations.add(null);
        messages.add(message);
      }
      if (message.isAnimation && !selectedMessage) continue;
      final video = mediaViewerVideoFor(message);
      final image = message.image;
      final isPhoto = message.isPhoto && image != null;
      final selectedAttachment = selectedMessage && image != null;
      if (!isPhoto &&
          (video == null || video.file.id <= 0) &&
          !selectedAttachment)
        continue;

      final index = items.length;
      items.add(image ?? TdFileRef(id: 0));
      videos.add(video);
      animations.add(message.isAnimation ? message.video : null);
      messages.add(message);
      if (selectedMessage && selectedImage == null) startIndex = index;
    }

    return MediaViewerSequence(
      items: items,
      videos: videos,
      animations: animations,
      messages: messages,
      startIndex: startIndex < 0 ? 0 : startIndex,
    );
  }

  final List<TdFileRef> items;
  final List<MediaViewerVideo?> videos;
  final List<TdFileRef?> animations;
  final List<ChatMessage?> messages;
  final int startIndex;

  bool get isEmpty => items.isEmpty;
}

class _FullImageViewerState extends State<FullImageViewer> {
  late final int _accountSlot;
  late final TdMediaReports _mediaReports;
  final _reportedContents = <int>{};
  late final PageController _pageController = PageController(
    initialPage: widget.startIndex.clamp(0, _max),
  );
  late final ScrollController _thumbController = ScrollController();
  late int _index = widget.startIndex.clamp(0, _max);
  final Set<int> _retainedStillPages = {};
  double _dragY = 0;
  bool _zoomed = false;
  bool _albumAdShown = false;
  PlusMediaSession? _ownedPlusSession;

  static const _thumbWidth = 52.0;
  static const _thumbHeight = 78.0;
  static const _thumbGap = 8.0;
  static const _thumbPad = 12.0;
  static const _filmstripHeight = 96.0;

  int get _max => widget.items.isEmpty ? 0 : widget.items.length - 1;

  bool get _showFilmstrip => widget.items.length > 1;

  TdFileRef? _animationAt(int i) {
    final list = widget.animations;
    if (list == null || i < 0 || i >= list.length) return null;
    return list[i];
  }

  MediaViewerVideo? _videoAt(int i) {
    final list = widget.videos;
    if (list == null || i < 0 || i >= list.length) return null;
    return list[i];
  }

  TdFileRef _refForExport(int i) {
    final clamped = i.clamp(0, widget.items.length - 1);
    final video = _videoAt(clamped);
    if (video != null) return video.file;
    return _animationAt(clamped) ?? widget.items[clamped];
  }

  @override
  void initState() {
    super.initState();
    _accountSlot = TdClient.shared.activeSlot;
    _mediaReports = TdMediaReports(accountSlot: _accountSlot);
    _retainedStillPages.add(_index);
    if (widget.enableAds) {
      // 媒体组插屏：滑过第 8 项后再展示，进入相册不立即弹。
      unawaited(VideoInterstitialController.media.preload());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollThumbIntoView());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.enableAds ||
        isDesktopPlatform ||
        PlusMediaScope.of(context) != null ||
        _ownedPlusSession != null) {
      return;
    }
    _ownedPlusSession = PlusMediaSession(
      chatContext: context,
      sourceValid: () => mounted,
    );
  }

  PlusMediaSession? get _plusSession =>
      PlusMediaScope.of(context) ?? _ownedPlusSession;

  @override
  void dispose() {
    _ownedPlusSession?.dispose();
    _pageController.dispose();
    _thumbController.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop();

  void _reportOpenedPage(int index) {
    if (!mounted ||
        index != _index ||
        !_mediaReports.isCurrent ||
        !(ModalRoute.of(context)?.isCurrent ?? true) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    final message = widget.messages?[index];
    if (message == null ||
        message.chatId == null ||
        message.id <= 0 ||
        !_reportedContents.add(message.id))
      return;
    unawaited(
      _mediaReports.opened(message.chatId!, message.id).then((ok) {
        if (!ok) _reportedContents.remove(message.id);
      }),
    );
  }

  void _onPageChanged(int i) {
    if (widget.enableAds && !_albumAdShown && i >= mediaAlbumAdAfterItems) {
      _albumAdShown = true;
      final albumKey =
          'album:${widget.items.length}:'
          '${widget.items.isEmpty ? 0 : widget.items.first.id}';
      unawaited(
        VideoInterstitialController.media.maybeShow(
          slotKey: albumKey,
          exempt: false,
          placement: _plusSession?.placement(AdPlacementKind.album, context),
        ),
      );
    }
    setState(() {
      _index = i;
      _retainedStillPages.add(i);
      _zoomed = false;
    });
    _scrollThumbIntoView();
  }

  void _scrollThumbIntoView() {
    if (!mounted || !_showFilmstrip || !_thumbController.hasClients) return;
    final viewport = _thumbController.position.viewportDimension;
    final count = widget.items.length;
    final contentWidth =
        count * _thumbWidth + math.max(0, count - 1) * _thumbGap;
    final sidePad = math.max(_thumbPad, (viewport - contentWidth) / 2);
    final target =
        sidePad + _index * (_thumbWidth + _thumbGap) + _thumbWidth / 2;
    final offset = (target - viewport / 2).clamp(
      0.0,
      _thumbController.position.maxScrollExtent,
    );
    AppMotion.scrollTo(
      context,
      _thumbController,
      offset,
      duration: MotionLevel.of(context).time(95, 185, 220),
    );
  }

  bool get _canSaveCurrent =>
      widget.messages?.elementAtOrNull(_index)?.product?.canSave ?? true;

  Future<void> _saveCurrent() async {
    if (widget.items.isEmpty || !_canSaveCurrent) return;
    if (await PermissionSettingsGuide.explainPriorDenial(
      context,
      DevicePermission.photos,
    )) {
      return;
    }
    if (!mounted || !_canSaveCurrent) return;
    final isVideo = _videoAt(_index) != null || _animationAt(_index) != null;
    final isAnimation =
        _animationAt(_index) != null && _videoAt(_index) == null;
    final ref = _refForExport(_index);
    final sourceMessage =
        widget.messages != null &&
            _index >= 0 &&
            _index < widget.messages!.length
        ? widget.messages![_index]
        : null;
    final key = DownloadKey(_accountSlot, ref.id);
    if (!ref.localIsCompleted &&
        DownloadCoordinator.shared
                .recordFor(ref.id, accountSlot: _accountSlot)
                ?.transferState !=
            DownloadTransferState.completed) {
      showToast(context, AppStringKeys.downloadManagerAdded);
    }
    final record = await DownloadCoordinator.shared.prepareExport(
      fileId: ref.id,
      kind: isAnimation
          ? DownloadMediaKind.animation
          : isVideo
          ? DownloadMediaKind.video
          : DownloadMediaKind.photo,
      accountSlot: _accountSlot,
      chatId: sourceMessage?.chatId,
      messageId: sourceMessage?.id,
      fileName: null,
      mimeType: isVideo ? 'video/mp4' : 'image/jpeg',
    );
    if (!mounted || record.cachedPath == null) return;
    if (!await DownloadCoordinator.shared.beginExport(key)) return;
    String? savedPath;
    String? savedName;
    final err = isVideo
        ? await saveVideoToDevice(
            ref,
            suggestedName: record.fileName,
            onGallerySaved: (location, name) {
              savedPath = location;
              savedName = name;
            },
            accountSlot: _accountSlot,
            onSaved: (path) => savedPath = path,
          )
        : await saveImageToDevice(
            ref,
            suggestedName: record.fileName,
            onGallerySaved: (location, name) {
              savedPath = location;
              savedName = name;
            },
            accountSlot: _accountSlot,
            onSaved: (path) => savedPath = path,
          );
    if (!mounted) return;
    if (err == null) {
      await DownloadCoordinator.shared.markExportCompleted(
        key,
        exportedFileName: savedName,
        exportedPath: !kIsWeb && (Platform.isIOS || Platform.isAndroid)
            ? savedPath ?? 'photos://recents'
            : savedPath,
      );
      if (!mounted) return;
      showToast(
        context,
        isVideo ? AppStringKeys.chatVideoSaved : AppStringKeys.chatImageSaved,
      );
      return;
    }
    if (err == 'cancelled') {
      await DownloadCoordinator.shared.markExportCancelled(key);
      return;
    }
    await DownloadCoordinator.shared.markExportFailed(key, err);
    if (!mounted) return;
    showToast(
      context,
      AppStrings.t(AppStringKeys.chatImageSaveFailed, {'value1': err}),
    );
  }

  void _goTo(int page) {
    if (page < 0 || page > _max || page == _index) return;
    if (AppMotion.reduced(context)) {
      _pageController.jumpToPage(page);
      return;
    }
    _pageController.animateToPage(
      page,
      duration: MotionLevel.of(context).time(105, 185, 220),
      curve: Curves.easeOutCubic,
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final mods = HardwareKeyboard.instance.logicalKeysPressed;
    final shortcut =
        mods.contains(LogicalKeyboardKey.metaLeft) ||
        mods.contains(LogicalKeyboardKey.metaRight) ||
        mods.contains(LogicalKeyboardKey.controlLeft) ||
        mods.contains(LogicalKeyboardKey.controlRight);
    if (shortcut && key == LogicalKeyboardKey.keyC) {
      unawaited(_copyCurrent());
      return KeyEventResult.handled;
    }
    if (shortcut && key == LogicalKeyboardKey.keyV) {
      unawaited(DesktopComposerPasteBridge.paste());
      return KeyEventResult.handled;
    }
    if (_zoomed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _goTo(_index - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _goTo(_index + 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _copyCurrent() async {
    if (widget.items.isEmpty) return;
    final ref = _refForExport(_index);
    final path = await TdFileCenter.shared.path(
      ref.id,
      accountSlot: _accountSlot,
    );
    if (!mounted) return;
    if (path == null || path.isEmpty) {
      showToast(context, AppStringKeys.mediaClipboardNotReady);
      return;
    }
    final exists = await File(path).exists();
    if (!mounted) return;
    if (!exists) {
      showToast(context, AppStringKeys.mediaClipboardNotReady);
      return;
    }
    final ok = await NavoClipboard.writeFiles([path]);
    if (!mounted) return;
    showToast(
      context,
      ok
          ? AppStringKeys.mediaClipboardCopied
          : AppStringKeys.mediaClipboardCopyFailed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_dragY.abs() / 260).clamp(0.0, 1.0);
    final media = MediaQuery.of(context);
    final topInset = media.padding.top;
    final bottomInset = media.padding.bottom;
    // Keep chrome clear of the image so the close control is never covered.
    const chromeHeight = 52.0;
    final imageTopPad = topInset + chromeHeight;
    final filmstripSpace = _showFilmstrip
        ? _filmstripHeight + bottomInset
        : 16.0 + bottomInset;

    final content = RepaintBoundary(
      child: EscDismissible(
        enabled: false,
        onEscape: _close,
        child: Focus(
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            backgroundColor: Colors.black.withValues(
              alpha: 1 - progress * 0.85,
            ),
            body: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: imageTopPad,
                  bottom: filmstripSpace,
                  child: GestureDetector(
                    onVerticalDragUpdate: _zoomed
                        ? null
                        : (d) => setState(() => _dragY += d.delta.dy),
                    onVerticalDragEnd: _zoomed
                        ? null
                        : (_) {
                            if (_dragY.abs() > 110) {
                              _close();
                            } else {
                              setState(() => _dragY = 0);
                            }
                          },
                    onVerticalDragCancel: _zoomed
                        ? null
                        : () => setState(() => _dragY = 0),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: _dragY),
                      duration: _dragY == 0
                          ? MotionLevel.of(context).time(0, 155, 225)
                          : Duration.zero,
                      curve: MotionLevel.of(context) == MotionLevel.rich
                          ? Curves.easeOutBack
                          : Curves.easeOutCubic,
                      builder: (context, y, child) => Transform.translate(
                        offset: Offset(0, y),
                        child: child,
                      ),
                      child: NotificationListener<ScrollEndNotification>(
                        onNotification: (notification) {
                          if (notification.depth == 0 &&
                              _retainedStillPages.length > 1) {
                            setState(() {
                              _retainedStillPages
                                ..clear()
                                ..add(_index);
                            });
                          }
                          return false;
                        },
                        child: PageView.builder(
                          controller: _pageController,
                          physics: _zoomed
                              ? const NeverScrollableScrollPhysics()
                              : const PageScrollPhysics(),
                          onPageChanged: _onPageChanged,
                          itemCount: widget.items.length,
                          itemBuilder: (context, i) => _ViewerPage(
                            key: ValueKey((
                              _accountSlot,
                              widget.items[i].id,
                              i,
                            )),
                            retainStill: _retainedStillPages.contains(i),
                            accountSlot: _accountSlot,
                            ref: widget.items[i],
                            animation: _animationAt(i),
                            video: _videoAt(i),
                            active: i == _index,
                            onContentFrame: () => _reportOpenedPage(i),
                            onZoomChanged: (z) {
                              if (z != _zoomed) setState(() => _zoomed = z);
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: topInset + 8,
                  left: 12,
                  right: 12,
                  height: chromeHeight - 8,
                  child: Opacity(
                    opacity: 1 - progress,
                    child: IgnorePointer(
                      ignoring: progress > 0.85,
                      child: NavoActionRow(
                        onMedia: true,
                        children: [
                          _circleAppIcon(HeroAppIcons.xmark, _close),
                          const Spacer(),
                          if (widget.items.length > 1)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              height: 32,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Text(
                                '${_index + 1} / ${widget.items.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          const Spacer(),
                          if (_canSaveCurrent)
                            _circleAppIcon(
                              HeroAppIcons.download,
                              () => unawaited(_saveCurrent()),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_showFilmstrip)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: _filmstripHeight + bottomInset,
                    child: Opacity(
                      opacity: 1 - progress,
                      child: IgnorePointer(
                        ignoring: progress > 0.85,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: bottomInset),
                          child: _filmstrip(),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final ownedSession = _ownedPlusSession;
    final viewer = MotionCue(
      initial: isDesktopPlatform,
      kind: MotionKind.pane,
      child: content,
    );
    return ownedSession == null
        ? viewer
        : PlusMediaScope(session: ownedSession, child: viewer);
  }

  Widget _filmstrip() {
    return SizedBox(
      height: _filmstripHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = widget.items.length;
          final contentWidth =
              count * _thumbWidth + math.max(0, count - 1) * _thumbGap;
          final sidePad = math.max(
            _thumbPad,
            (constraints.maxWidth - contentWidth) / 2,
          );
          return ListView.separated(
            controller: _thumbController,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(sidePad, 8, sidePad, 10),
            itemCount: count,
            separatorBuilder: (_, _) => const SizedBox(width: _thumbGap),
            itemBuilder: (context, i) {
              final selected = i == _index;
              final ref = widget.items[i];
              final thumbnailId = ref.thumbnail?.id ?? 0;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _goTo(i),
                child: AnimatedContainer(
                  duration: MotionLevel.of(context).time(70, 160, 210),
                  width: _thumbWidth,
                  height: _thumbHeight,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected ? Colors.white : Colors.white24,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      TDImage(
                        placeholderColor: Colors.black,
                        photo: ref,
                        cornerRadius: 0,
                        loadIntent: MediaImageLoadIntent.thumbnail,
                        upgradeToPreview:
                            thumbnailId <= 0 || thumbnailId == ref.id,
                        fitDecodeBounds: true,
                        cacheWidth:
                            (_thumbWidth *
                                    MediaQuery.devicePixelRatioOf(context))
                                .ceil(),
                        cacheHeight:
                            (_thumbHeight *
                                    MediaQuery.devicePixelRatioOf(context))
                                .ceil(),
                      ),
                      if (_videoAt(i) != null)
                        Center(
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              shape: BoxShape.circle,
                            ),
                            child: const Center(
                              child: AppIcon(
                                HeroAppIcons.play,
                                size: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _circleAppIcon(AppIconData name, VoidCallback onTap) =>
      NavoGlassIconButton(
        size: 40,
        semantic: GlassSemantic.mediaControl,
        icon: AppIcon(name, size: 18, color: Colors.white),
        onPressed: onTap,
      );
}

class _ViewerPage extends StatefulWidget {
  const _ViewerPage({
    super.key,
    required this.retainStill,
    required this.accountSlot,
    required this.ref,
    required this.onZoomChanged,
    required this.onContentFrame,
    this.animation,
    this.video,
    this.active = true,
  });
  final bool retainStill;
  final int accountSlot;
  final TdFileRef ref;
  final TdFileRef? animation;
  final MediaViewerVideo? video;
  final bool active;
  final ValueChanged<bool> onZoomChanged;
  final VoidCallback onContentFrame;

  @override
  State<_ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<_ViewerPage> {
  final _controller = TransformationController();
  File? _file;
  ImageProvider<Object>? _stillProvider;
  int? _stillProviderWidth;
  int _loadGeneration = 0;

  bool get _isVideo => widget.video != null;
  bool get _isAnimated => widget.animation != null && !_isVideo;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransform);
    if (_isVideo) {
      // Video pages never zoom; keep the page interactive for tap-to-play.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onZoomChanged(false);
      });
    } else if (_isAnimated) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onZoomChanged(false);
      });
    } else if (widget.active) {
      _loadStill();
    }
  }

  @override
  void didUpdateWidget(_ViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final mediaChanged =
        oldWidget.accountSlot != widget.accountSlot ||
        oldWidget.ref.id != widget.ref.id ||
        oldWidget.animation?.id != widget.animation?.id ||
        oldWidget.video?.file.id != widget.video?.file.id;
    if (mediaChanged) {
      _releaseStillImage();
      _file = null;
      _loadGeneration++;
      if (_isVideo || _isAnimated) {
        widget.onZoomChanged(false);
      } else if (widget.active) {
        _loadStill();
      }
    }
    if (!mediaChanged &&
        !_isVideo &&
        !_isAnimated &&
        widget.active != oldWidget.active) {
      if (widget.active) {
        if (_file == null) _loadStill();
      } else {
        _loadGeneration++;
        _controller.value = Matrix4.identity();
      }
    }
    if (!widget.retainStill && oldWidget.retainStill) {
      _file = null;
      _releaseStillImage();
    }
    if (_isAnimated && widget.active != oldWidget.active && widget.active) {
      widget.onZoomChanged(false);
    }
  }

  void _loadStill() {
    final generation = ++_loadGeneration;
    TdFileCenter.shared
        .path(widget.ref.id, accountSlot: widget.accountSlot)
        .then((path) {
          if (mounted &&
              widget.active &&
              generation == _loadGeneration &&
              path != null) {
            setState(() => _file = File(path));
          }
        });
  }

  void _releaseStillImage() {
    final provider = _stillProvider;
    _stillProvider = null;
    _stillProviderWidth = null;
    if (provider != null) unawaited(provider.evict());
  }

  void _onTransform() {
    widget.onZoomChanged(_controller.value.getMaxScaleOnAxis() > 1.01);
  }

  void _zoomBy(double factor, Offset focal) {
    final scale = _controller.value.getMaxScaleOnAxis();
    final nextScale = (scale * factor).clamp(1.0, 5.0);
    if ((nextScale - scale).abs() < 0.001) return;

    final focalScene = _controller.toScene(focal);
    final next = Matrix4.identity()
      ..translateByDouble(focal.dx, focal.dy, 0, 1)
      ..scaleByDouble(nextScale, nextScale, 1, 1)
      ..translateByDouble(-focalScene.dx, -focalScene.dy, 0, 1);
    _controller.value = next;
  }

  @override
  void dispose() {
    _loadGeneration++;
    _releaseStillImage();
    _controller.removeListener(_onTransform);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isVideo) {
      return _buildVideo(context);
    }
    if (_isAnimated) {
      return _buildAnimated(context);
    }
    return _buildStill(context);
  }

  Widget _buildVideo(BuildContext context) {
    final video = widget.video!;
    // Off-screen pages keep a static thumbnail so PageView recycles cheaply;
    // swiping away from a playing video disposes the inline player (audio
    // stops immediately).
    if (!widget.active) {
      return _videoThumbWithBadge(context);
    }
    return _ViewerVideoPage(
      message: video.message,
      video: video.file,
      thumb: widget.ref,
    );
  }

  Widget _videoThumbWithBadge(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        TDImage(
          placeholderColor: Colors.black,
          photo: widget.ref,
          cornerRadius: 0,
          fit: BoxFit.contain,
          loadIntent: MediaImageLoadIntent.thumbnail,
        ),
        Center(
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white38),
            ),
            child: const Center(
              child: AppIcon(HeroAppIcons.play, size: 30, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAnimated(BuildContext context) {
    final animation = widget.animation!;
    // Off-screen pages keep a static thumb so PageView can recycle decoders.
    if (!widget.active) {
      return SizedBox.expand(
        child: TDImage(
          photo: widget.ref,
          placeholderColor: Colors.black,
          cornerRadius: 0,
          fit: BoxFit.contain,
        ),
      );
    }
    return SizedBox.expand(
      child: InlineAnimationView(
        file: animation,
        onReady: () {
          if (widget.active) widget.onContentFrame();
        },
        thumb: widget.ref,
        cornerRadius: 0,
        fit: BoxFit.contain,
      ),
    );
  }

  Widget _buildStill(BuildContext context) {
    final media = MediaQuery.of(context);
    // Bound both axes using ResizeImagePolicy.fit. Width-only decoding lets a
    // very tall photo expand to an enormous decoded height (hundreds of MiB).
    final cacheWidth =
        (math.max(media.size.width, media.size.height) * media.devicePixelRatio)
            .ceil()
            .clamp(1, 2560);
    if (_file != null &&
        (_stillProvider == null || _stillProviderWidth != cacheWidth)) {
      _releaseStillImage();
      _stillProviderWidth = cacheWidth;
      _stillProvider = ResizeImage(
        FileImage(_file!),
        width: cacheWidth,
        height: cacheWidth,
        policy: ResizeImagePolicy.fit,
      );
    }
    return Listener(
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent) return;
        final factor = event.scrollDelta.dy > 0 ? 0.9 : 1.1;
        _zoomBy(factor, event.localPosition);
      },
      child: InteractiveViewer(
        transformationController: _controller,
        minScale: 1,
        maxScale: 5,
        child: SizedBox.expand(
          child: FirstFrameImage(
            image: _stillProvider,
            blendPreview: widget.active,
            onFrame: () {
              if (widget.active) widget.onContentFrame();
            },
            mediaIdentity: (widget.accountSlot, widget.ref.id),
            placeholder: _stillPlaceholder(),
          ),
        ),
      ),
    );
  }

  Widget _stillPlaceholder() {
    final ref = widget.ref;
    final preview = TDImage(
      placeholderColor: Colors.black,
      photo: ref,
      cornerRadius: 0,
      fit: BoxFit.contain,
      cacheWidth: 512,
      loadIntent: MediaImageLoadIntent.thumbnail,
      upgradeToPreview: false,
    );
    // Adjacent pages are visible during a drag before their full-size image
    // decodes. Keep the preview contained on black instead of flashing a
    // full-viewport blurred cover, including when a swipe is cancelled.
    return MediaViewerPlaceholder(child: preview);
  }
}

/// Inline chat-video page for the mixed media viewer: idle thumbnail with a
/// play badge, tap to start streaming playback (audio on), tap again to
/// pause. Disposal stops playback and cancels the in-flight download.
class _ViewerVideoPage extends StatefulWidget {
  const _ViewerVideoPage({
    required this.message,
    required this.video,
    required this.thumb,
  });

  final ChatMessage message;
  final TdFileRef video;
  final TdFileRef thumb;

  @override
  State<_ViewerVideoPage> createState() => _ViewerVideoPageState();
}

class _ViewerVideoPageState extends State<_ViewerVideoPage> {
  final _contentReports = TdMediaReports();
  bool _contentReported = false;
  VideoPlayerController? _controller;
  MediaSession? _session;
  TdVideoStreamServer? _server;
  bool _loading = false;
  bool _failed = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _wasPlaying = false;
  int _lastPosMs = 0;
  bool _postRollFired = false;
  bool _screenWakeHeld = false;
  bool _pausedForAd = false;

  @override
  void initState() {
    super.initState();
    VideoInterstitialController.shared.enterVideoSession(widget.video.id);
  }

  @override
  void dispose() {
    AdAudioGuard.instance.unregister(
      pause: _pauseForAd,
      resume: _resumeAfterAd,
    );
    final controller = _controller;
    final session = _session;
    final server = _server;
    _controller = null;
    _session = null;
    _server = null;
    if (controller != null) {
      controller.removeListener(_onTick);
    }
    if (session != null) {
      session.removeReleaseListener(_onSessionReleased);
      unawaited(session.release());
    } else if (controller != null) {
      unawaited(MediaSessionCoordinator.shared.disposeController(controller));
    }
    if (server != null) {
      unawaited(server.close(cancelWhenUnused: true));
    }
    VideoInterstitialController.shared.leaveVideoSession(widget.video.id);
    if (_screenWakeHeld) {
      _screenWakeHeld = false;
      unawaited(WakelockPlus.disable());
    }
    super.dispose();
  }

  /// 视频播放中保持屏幕常亮（移动端防休眠黑屏）；仅状态变化时调用插件。
  void _syncScreenWake() {
    final want = _controller?.value.isPlaying ?? false;
    if (want == _screenWakeHeld) return;
    _screenWakeHeld = want;
    unawaited(want ? WakelockPlus.enable() : WakelockPlus.disable());
  }

  Future<void> _play() async {
    final controller = _controller;
    if (controller != null) {
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        await controller.play();
      }
      _syncScreenWake();
      if (mounted) setState(() {});
      return;
    }
    final video = widget.video;
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
      _postRollFired = false;
    });
    // 长视频 pre-roll：首次初始化前展示（频率受限）；广告未就绪直接跳过。
    final duration = widget.message.videoDuration == null
        ? null
        : Duration(seconds: widget.message.videoDuration!);
    final exempt = !isLongVideo(duration);
    final adClient = TdClient.shared.requestClientId;
    final preRoll = await VideoInterstitialController.shared.maybeShowPreRoll(
      videoId: video.id,
      exempt: exempt,
      placement: PlusMediaScope.of(
        context,
      )?.placement(AdPlacementKind.preRoll, context),
    );
    await preRoll.settled;
    if (!mounted || TdClient.shared.requestClientId != adClient) return;
    final server = TdVideoStreamServer(
      video.id,
      durationSeconds: widget.message.videoDuration ?? 0,
    );
    MediaSession? openingSession;
    try {
      final uri = await server.start();
      if (!mounted) {
        await server.close(cancelWhenUnused: true);
        return;
      }
      if (uri == null) {
        throw StateError('video stream unavailable');
      }
      openingSession = await _openStreamingSessionWithRetry(uri);
      final controller = openingSession.controller;
      await controller
          .setVolume(CallSessionCoordinator.shared.occupied ? 0 : 1)
          .timeout(const Duration(seconds: 4));
      controller.addListener(_onTick);
      if (!mounted) {
        controller.removeListener(_onTick);
        await openingSession.release();
        openingSession = null;
        await server.close(cancelWhenUnused: true);
        return;
      }
      await controller.play().timeout(const Duration(seconds: 8));

      if (!mounted) {
        controller.removeListener(_onTick);
        await openingSession.release();
        openingSession = null;
        await server.close(cancelWhenUnused: true);
        return;
      }
      openingSession.addReleaseListener(_onSessionReleased);
      setState(() {
        _server = server;
        _session = openingSession;
        _controller = controller;
        _loading = false;
        _duration = controller.value.duration;
      });
      openingSession = null;
      AdAudioGuard.instance.register(
        pause: _pauseForAd,
        resume: _resumeAfterAd,
      );
      _syncScreenWake();
      if (mounted) setState(() {});
    } catch (_) {
      await openingSession?.release();
      await server.close(cancelWhenUnused: true);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<MediaSession> _openStreamingSessionWithRetry(Uri uri) async {
    const retryDelays = <Duration>[
      Duration(milliseconds: 700),
      Duration(milliseconds: 1400),
    ];
    Object? lastError;
    StackTrace? lastStackTrace;
    for (var attempt = 0; attempt <= retryDelays.length; attempt++) {
      try {
        return await MediaSessionCoordinator.shared.open(
          MediaSource.network(uri),
          kind: MediaKind.video,
          owner: MediaSessionOwner.fullscreen,
        );
      } catch (error, stackTrace) {
        lastError = error;
        lastStackTrace = stackTrace;
        if (attempt >= retryDelays.length || !mounted) break;
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
    Error.throwWithStackTrace(
      lastError ?? StateError('video initialization failed'),
      lastStackTrace ?? StackTrace.current,
    );
  }

  void _onTick() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _syncScreenWake();
    final position = controller.value.position;
    final playing = controller.value.isPlaying;
    final chatId = widget.message.chatId;
    if (!_contentReported &&
        playing &&
        position > Duration.zero &&
        chatId != null) {
      _contentReported = true;
      unawaited(
        _contentReports.opened(chatId, widget.message.id).then((ok) {
          if (!ok) _contentReported = false;
        }),
      );
    }
    // 自然播放完成 → post-roll（与 pre-roll 共享频率池；手动 seek 到结尾不触发）。
    if (!_postRollFired &&
        controller.value.duration > Duration.zero &&
        position >= controller.value.duration &&
        _wasPlaying &&
        position.inMilliseconds - _lastPosMs <= 2500) {
      _postRollFired = true;
      unawaited(
        VideoInterstitialController.shared.maybeShowPostRoll(
          videoId: widget.video.id,
          placement: PlusMediaScope.of(
            context,
          )?.placement(AdPlacementKind.postRoll, context),
        ),
      );
    }
    if ((position.inMilliseconds - _lastPosMs).abs() >= 200 ||
        playing != _wasPlaying) {
      _lastPosMs = position.inMilliseconds;
      _wasPlaying = playing;
      setState(() {
        _position = position;
        _duration = controller.value.duration;
      });
    }
  }

  void _onSessionReleased() {
    final controller = _controller;
    final server = _server;
    controller?.removeListener(_onTick);
    _session = null;
    _controller = null;
    _server = null;
    if (server != null) unawaited(server.close());
    _syncScreenWake();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = false;
    });
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted && _controller == null && !_loading) unawaited(_play());
    });
  }

  Future<void> _pauseForAd() async {
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      _pausedForAd = true;
      await controller.pause();
    }
  }

  Future<void> _resumeAfterAd() async {
    if (!_pausedForAd) return;
    _pausedForAd = false;
    await _controller?.play();
  }

  String _format(Duration d) {
    final total = d.inSeconds;
    final m = (total ~/ 60).toString();
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Stack(
        fit: StackFit.expand,
        children: [
          TDImage(
            placeholderColor: Colors.black,
            photo: widget.thumb,
            cornerRadius: 0,
            fit: BoxFit.contain,
            loadIntent: MediaImageLoadIntent.thumbnail,
          ),
          const Center(
            child: CircularProgressIndicator(
              valueColor: AlwaysStoppedAnimation(Colors.white),
            ),
          ),
        ],
      );
    }
    if (_failed) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_play()),
        child: Stack(
          fit: StackFit.expand,
          children: [
            TDImage(
              placeholderColor: Colors.black,
              photo: widget.thumb,
              cornerRadius: 0,
              fit: BoxFit.contain,
              loadIntent: MediaImageLoadIntent.thumbnail,
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    AppStringKeys.videoPlayerLoadFailed.l10n(context),
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    AppStrings.t(AppStringKeys.videoPlayerRetry),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final controller = _controller;
    if (controller == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_play()),
        child: Stack(
          fit: StackFit.expand,
          children: [
            TDImage(
              placeholderColor: Colors.black,
              photo: widget.thumb,
              cornerRadius: 0,
              fit: BoxFit.contain,
              loadIntent: MediaImageLoadIntent.thumbnail,
            ),
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white38),
                ),
                child: const Center(
                  child: AppIcon(
                    HeroAppIcons.play,
                    size: 30,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final aspect = controller.value.aspectRatio > 0
        ? controller.value.aspectRatio
        : 16 / 9;
    final progress = _duration.inMilliseconds <= 0
        ? 0.0
        : (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(_play()),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (controller.value.volume == 0)
            Positioned(
              top: 56,
              right: 16,
              child: NavoGlassIconButton(
                semantic: GlassSemantic.mediaControl,
                semanticLabel: AppStrings.t('groupCallUnmute'),
                icon: const Icon(Icons.volume_off, color: Colors.white),
                onPressed: () async {
                  if (!await CallSessionCoordinator.shared.requestStop() ||
                      !mounted)
                    return;
                  await controller.setVolume(1);
                  if (mounted) setState(() {});
                },
              ),
            ),

          Center(
            child: AspectRatio(
              aspectRatio: aspect,
              child: VideoPlayer(controller),
            ),
          ),
          if (!controller.value.isPlaying)
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white38),
                ),
                child: const Center(
                  child: AppIcon(
                    HeroAppIcons.play,
                    size: 30,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black.withValues(alpha: 0.45),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: progress,
                    backgroundColor: Colors.white24,
                    color: Colors.white,
                    minHeight: 2,
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      '${_format(_position)} / ${_format(_duration)}',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fullscreen native-ad page interleaved into the media album pager.
/// Renders a plain black page until a fill arrives — never a skeleton.
