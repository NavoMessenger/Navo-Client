//
//  story_viewer_view.dart
//
//  Full-screen story player ("动态" / Stories). Black canvas with segmented
//  progress bars, a compact header (avatar + name + close), the current story's
//  media (photo, or a video thumbnail with a play overlay), and an optional
//  caption. Left third taps go back, right two-thirds advance; running off
//  either end dismisses. Port of the Swift `StoryViewerView`.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:video_player/video_player.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../chat/link_handler.dart';
import '../community_passport/badge_link.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/media_loading_backdrop.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../media/media_session_coordinator.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_reports.dart';
import 'story_actions.dart';
import 'story_management.dart';

class _StoryMedia {
  _StoryMedia(
    this.imageFile,
    this.caption,
    this.badge,
    this.isVideo,
    this.videoFile,
    this.forwardable,
    this.replyable,
    this.manageable,
  );
  final bool forwardable, replyable, manageable;
  final TdFileRef? imageFile; // photo, or a video's thumbnail
  final String caption;
  final BadgeLink? badge;
  final bool isVideo;
  final TdFileRef? videoFile; // playable video file (video stories)
}

class StoryViewerView extends StatefulWidget {
  const StoryViewerView({
    super.key,
    required this.chatId,
    required this.storyIds,
    this.initialIndex = 0,
    this.expectedClientId,
  });
  final int chatId;
  final List<int> storyIds;
  final int initialIndex;
  final int? expectedClientId;

  @override
  State<StoryViewerView> createState() => _StoryViewerViewState();
}

class _StoryViewerViewState extends State<StoryViewerView>
    with WidgetsBindingObserver {
  late final int _accountSlot;
  late final TdMediaReports _reports;
  late final TdStoryExposure _storyExposure;
  int _loadGeneration = 0;
  int? _exposedStory;
  int _index = 0;
  String _senderName = AppStringKeys.tabMoments;
  TdFileRef? _senderPhoto;
  _StoryMedia? _current;
  bool _loadError =
      false; // getStory failed/timed out → show a message, not a spinner
  VideoPlayerController?
  _videoController; // inline video playback (video stories)
  bool _videoStarting = false;
  bool _acting = false;
  StreamSubscription<int>? _accountChanges;
  StreamSubscription<TdObject>? _storyUpdates;

  bool get _active =>
      mounted &&
      _reports.isCurrent &&
      (widget.expectedClientId == null ||
          widget.expectedClientId == _reports.clientId) &&
      !AppLockController.shared.locked &&
      !AppLockController.shared.decoyMode;

  void _invalidate() {
    if (!mounted) return;
    _loadGeneration++;
    _exposedStory = null;
    unawaited(_storyExposure.hide());
    final player = _videoController;
    _videoController = null;
    if (player != null)
      unawaited(MediaSessionCoordinator.shared.disposeController(player));
    setState(() {
      _current = null;
      _loadError = true;
      if (!_active) {
        _senderPhoto = null;
        _senderName = '';
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _accountChanges?.cancel();
    _storyUpdates?.cancel();
    _loadGeneration++;
    unawaited(_storyExposure.close());
    final controller = _videoController;
    if (controller != null) {
      unawaited(MediaSessionCoordinator.shared.disposeController(controller));
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _accountSlot = TdClient.shared.activeSlot;
    _reports = TdMediaReports(accountSlot: _accountSlot);
    _storyExposure = TdStoryExposure(_reports);
    if (widget.storyIds.isNotEmpty) {
      _index = widget.initialIndex.clamp(0, widget.storyIds.length - 1);
    }
    if (!_active || widget.storyIds.isEmpty) {
      _loadError = true;
      return;
    }
    _accountChanges = TdClient.shared.onActiveClientChanged.listen((_) {
      if (!_active) _invalidate();
    });
    _storyUpdates = TdClient.shared
        .subscribe(types: const {'updateStoryDeleted', 'updateStory'})
        .listen((event) {
          if (!_active) return;
          if (event.type == 'updateStoryDeleted' &&
              event.int64('story_poster_chat_id') == widget.chatId &&
              event.integer('story_id') == widget.storyIds[_index]) {
            _invalidate();
          }
          final updated = event.obj('story');
          if (updated?.int64('poster_chat_id') == widget.chatId &&
              updated?.integer('id') == widget.storyIds[_index] &&
              _current != null) {
            // Drop stale media or controls when the publisher changes or removes a story.
            final media = _current!;
            if (storyCommands(updated!).isNotEmpty != media.manageable ||
                (updated['can_be_forwarded'] == true) != media.forwardable ||
                (updated['can_be_replied'] == true && widget.chatId > 0) !=
                    media.replyable ||
                BadgeLink.fromStory(updated)?.url != media.badge?.url ||
                (updated.obj('caption')?.str('text') ?? '') != media.caption) {
              unawaited(_load(_index));
            }
          }
        });
    _resolveSender();
    _load(_index);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      unawaited(_videoController?.pause());
      _exposedStory = null;
      unawaited(_storyExposure.hide());
    } else if (_active && widget.storyIds.isNotEmpty) {
      unawaited(_load(_index));
    }
  }

  Future<void> _resolveSender() async {
    try {
      final chat = await TdClient.shared.queryTo({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      }, _reports.clientId);
      if (!_active) return;
      setState(() {
        final t = chat.str('title');
        if (t != null && t.isNotEmpty) _senderName = t;
        _senderPhoto = TDParse.smallPhoto(chat.obj('photo'));
      });
    } catch (_) {}
  }

  Future<void> _load(int index) async {
    if (!_active || index < 0 || index >= widget.storyIds.length) return;
    final generation = ++_loadGeneration;
    _exposedStory = null;
    unawaited(_storyExposure.hide());
    final sid = widget.storyIds[index];
    // Tear down any inline video from the previous story.
    final previousController = _videoController;
    _videoController = null;
    if (previousController != null) {
      unawaited(
        MediaSessionCoordinator.shared.disposeController(previousController),
      );
    }
    _videoStarting = false;
    setState(() {
      _current = null;
      _loadError = false;
    });

    try {
      final story = await TdClient.shared
          .queryTo(
            {
              '@type': 'getStory',
              'story_poster_chat_id': widget.chatId,
              'story_id': sid,
              'only_local': false,
            },
            _reports.clientId,
            refresh: true,
          )
          .timeout(const Duration(seconds: 20));
      if (!_active ||
          story.type != 'story' ||
          story.int64('poster_chat_id') != widget.chatId ||
          story.integer('id') != sid)
        throw const FormatException();
      final content = story.obj('content');
      final caption = story.obj('caption')?.str('text') ?? '';
      TdFileRef? imageFile;
      TdFileRef? videoFile;
      var isVideo = false;
      switch (content?.type) {
        case 'storyContentPhoto':
          final photo = content?.obj('photo');
          final sizes = photo?.objects('sizes');
          final best = (sizes != null && sizes.isNotEmpty)
              ? sizes.reduce(
                  (a, b) =>
                      (a.integer('width') ?? 0) >= (b.integer('width') ?? 0)
                      ? a
                      : b,
                )
              : null;
          imageFile = TDParse.fileRef(
            best?.obj('photo'),
            miniThumb: TDParse.decodeMiniThumb(photo?.obj('minithumbnail')),
          );
        case 'storyContentVideo':
          final video = content?.obj('video');
          imageFile = TDParse.fileRef(
            video?.obj('thumbnail')?.obj('file'),
            miniThumb: TDParse.decodeMiniThumb(video?.obj('minithumbnail')),
          );
          videoFile = TDParse.fileRef(video?.obj('video'));
          isVideo = true;
      }
      if (!mounted ||
          !_reports.isCurrent ||
          generation != _loadGeneration ||
          _index != index)
        return;
      setState(
        () => _current = _StoryMedia(
          imageFile,
          caption,
          BadgeLink.fromStory(story),
          isVideo,
          videoFile,
          story.boolean('can_be_forwarded') == true,
          story.boolean('can_be_replied') == true && widget.chatId > 0,
          storyCommands(story).isNotEmpty,
        ),
      );
    } catch (_) {
      if (mounted &&
          _reports.isCurrent &&
          generation == _loadGeneration &&
          _index == index)
        setState(() => _loadError = true);
    }
  }

  void _storyFrame(int index, _StoryMedia media) {
    if (!mounted ||
        index != _index ||
        media != _current ||
        !_reports.isCurrent ||
        !(ModalRoute.of(context)?.isCurrent ?? true) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    final id = widget.storyIds[index];
    if (_exposedStory == id) return;
    _exposedStory = id;
    unawaited(_storyExposure.show(widget.chatId, id));
  }

  /// Tapping a video story plays it inline (downloading on demand) and toggles
  /// play/pause thereafter; tapping a photo does nothing (navigation is
  /// swipe-only).
  Future<void> _onTapMedia() async {
    final m = _current;
    if (_acting || !_active || m == null || !m.isVideo || m.videoFile == null)
      return;

    final existing = _videoController;
    if (existing != null && existing.value.isInitialized) {
      setState(() {
        existing.value.isPlaying ? existing.pause() : existing.play();
      });
      return;
    }
    if (_videoStarting) return;
    _videoStarting = true;

    final path = await TdFileCenter.shared.path(
      m.videoFile!.id,
      accountSlot: _accountSlot,
    );
    if (!_active || _acting || _current != m || path == null) {
      _videoStarting = false;
      return;
    }
    final c = MediaSessionCoordinator.shared.createFileController(path);
    try {
      await c.initialize();
      if (!_active ||
          _acting ||
          _current != m ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        await MediaSessionCoordinator.shared.disposeController(c);
        _videoStarting = false;
        return;
      }
      await c.setLooping(true);
      await c.play();
    } catch (_) {
      await MediaSessionCoordinator.shared.disposeController(c);
      _videoStarting = false;
      return;
    }
    if (!_active || _acting || _current != m) {
      await MediaSessionCoordinator.shared.disposeController(c);
      _videoStarting = false;
      return;
    }
    c.addListener(() {
      if (mounted) setState(() {});
    });
    setState(() {
      _videoController = c;
      _videoStarting = false;
    });
  }

  void _goPrevious() {
    if (_index > 0) {
      setState(() => _index--);
      _load(_index);
    } else {
      Navigator.of(context).pop();
    }
  }

  void _goNext() {
    if (_index < widget.storyIds.length - 1) {
      setState(() => _index++);
      _load(_index);
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _send({required bool reply}) async {
    if (_acting || !_active || _current == null) return;
    final generation = _loadGeneration;
    final sid = widget.storyIds[_index];
    bool current() =>
        _active &&
        generation == _loadGeneration &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    setState(() => _acting = true);
    try {
      await _videoController?.pause();
      if (!current() || !mounted) return;
      var destination = widget.chatId;
      String? text;
      if (reply) {
        var value = '';
        text = await showGlassDialog<String>(
          context: context,
          title: AppStrings.t(AppStringKeys.momentsReplyToUser, {
            'value1': _senderName,
          }),
          content: TextField(
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            maxLength: 4096,
            onChanged: (s) => value = s,
          ),
          actions: (ctx) => [
            glassDialogAction(
              label: AppStrings.t(AppStringKeys.countryPickerCancel),
              onTap: () => Navigator.pop(ctx),
            ),
            glassDialogAction(
              label: AppStrings.t(AppStringKeys.composerSend),
              emphasized: true,
              onTap: () {
                if (value.trim().isNotEmpty) Navigator.pop(ctx, value);
              },
            ),
          ],
        );
        if (text == null) return;
      } else {
        final selected = await NavoRouter.pushPage<ChatSummary>(
          context,
          ChatPickerView(
            title: AppStringKeys.chatForwardToTitle,
            chatFilter: (chat) =>
                chat.kind != ChatKind.secret && chat.kind != ChatKind.unknown,
          ),
        );
        if (selected == null || !current() || !mounted) return;
        destination = selected.id;
        if (!await confirmDialog(
          context,
          title: AppStringKeys.chatForwardToTitle,
          message: selected.title,
          confirmText: AppStringKeys.composerSend,
        ))
          return;
      }
      bool ready() => current() && ModalRoute.isCurrentOf(context) == true;
      if (!ready()) return;
      final actions = StoryActions(
        widget.chatId,
        sid,
        (q) => TdClient.shared.queryTo(q, _reports.clientId, refresh: true),
        ready,
      );
      final accepted = await actions.send(destination, reply: text);
      if (mounted && current())
        showToast(
          context,
          accepted
              ? AppStringKeys.deliverySending
              : AppStringKeys.deliveryFailed,
        );
    } catch (_) {
      if (mounted && current())
        showToast(context, AppStringKeys.deliveryFailed);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _manage() async {
    if (_acting || !_active || _current?.manageable != true) return;
    final generation = _loadGeneration;
    final sid = widget.storyIds[_index];
    bool current() =>
        _active &&
        generation == _loadGeneration &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    setState(() => _acting = true);
    try {
      await _videoController?.pause();
      if (!mounted || !current()) return;
      await manageStory(
        context,
        widget.chatId,
        sid,
        (q) => TdClient.shared.queryTo(q, _reports.clientId, refresh: true),
        current,
      );
    } catch (_) {
      if (mounted && current())
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  double _fill(int i) => i < _index ? 1 : (i == _index ? 0.7 : 0);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _goPrevious();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _goNext();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final badge = _current?.badge;
    final compact = MediaQuery.sizeOf(context).height < 450;
    final footer = badge == null ? 0.0 : (compact ? 58.0 : 96.0) + bottom;
    return EscDismissible(
      enabled: false,
      onEscape: () => Navigator.of(context).maybePop(),
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              // Full-bleed media fills the screen behind the chrome.
              Positioned.fill(
                top: badge == null ? 0 : top + 80,
                bottom: footer,
                child: _media(),
              ),
              // Top scrim so the white progress bars + name stay legible over
              // bright media.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: top + 140,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.45),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Column(
                children: [
                  SizedBox(height: top + 12),
                  // Progress bars
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        for (var i = 0; i < widget.storyIds.length; i++)
                          Expanded(
                            child: Container(
                              height: 2.5,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.3),
                                borderRadius: BorderRadius.circular(2),
                              ),
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: _fill(i),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Header
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                    child: Row(
                      children: [
                        PhotoAvatar(
                          title: _senderName,
                          photo: _senderPhoto,
                          size: 34,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _senderName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: AppTextSize.body,
                              fontWeight: FontWeight.w500,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (_current?.manageable == true)
                          IconButton(
                            tooltip: AppStrings.t(AppStringKeys.chatMenuMore),
                            onPressed: _acting ? null : _manage,
                            icon: const Icon(
                              Icons.more_horiz_rounded,
                              color: Colors.white,
                            ),
                          ),
                        if (_current?.replyable == true)
                          IconButton(
                            tooltip: AppStrings.t(
                              AppStringKeys.momentsReplyToUser,
                              {'value1': _senderName},
                            ),
                            onPressed: _acting
                                ? null
                                : () => _send(reply: true),
                            icon: const Icon(
                              Icons.reply_rounded,
                              color: Colors.white,
                            ),
                          ),
                        if (_current?.forwardable == true)
                          IconButton(
                            tooltip: AppStrings.t(
                              AppStringKeys.messageActionForward,
                            ),
                            onPressed: _acting
                                ? null
                                : () => _send(reply: false),
                            icon: const Icon(
                              Icons.forward_outlined,
                              color: Colors.white,
                            ),
                          ),
                        GestureDetector(
                          onTap: () => Navigator.of(context).pop(),
                          child: const SizedBox(
                            width: 36,
                            height: 36,
                            child: AppIcon(
                              HeroAppIcons.xmark,
                              size: 22,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (badge == null &&
                      _current != null &&
                      _current!.caption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _current!.caption,
                          style: const TextStyle(
                            fontSize: AppTextSize.body,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  SizedBox(height: MediaQuery.of(context).padding.bottom),
                ],
              ),
              // Swipe left/right to move between stories; tap a video to play it.
              Positioned.fill(
                top: top + 96,
                bottom: footer,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _onTapMedia,
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (v < -150) {
                      _goNext();
                    } else if (v > 150) {
                      _goPrevious();
                    }
                  },
                  child: const SizedBox.expand(),
                ),
              ),
              if (badge != null)
                Positioned(
                  bottom: bottom,
                  left: 16,
                  right: 16,
                  height: footer - bottom,
                  child: BadgeStoryAction(
                    link: badge,
                    caption: _current!.caption,
                    compact: compact,
                    onOpen: () {
                      if (!_active || _acting || _current?.badge != badge)
                        return;
                      unawaited(_videoController?.pause());
                      unawaited(openLink(context, badge.url));
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _media() {
    if (_loadError) {
      return _storyBackdrop(
        child: Center(
          child: Text(
            AppStringKeys.storyLoadFailed.l10n(context),
            style: const TextStyle(
              fontSize: AppTextSize.body,
              color: Colors.white70,
            ),
          ),
        ),
      );
    }
    final index = _index;
    final story = _current;
    if (story == null) {
      return _storyBackdrop(
        child: const Center(
          child: CircularProgressIndicator(
            valueColor: AlwaysStoppedAnimation(Colors.white),
          ),
        ),
      );
    }
    if (story.imageFile == null) {
      // Loaded, but a content type we don't render (live / unsupported).
      return Center(
        child: Text(
          AppStringKeys.storyUnsupported.l10n(context),
          style: const TextStyle(
            fontSize: AppTextSize.body,
            color: Colors.white70,
          ),
        ),
      );
    }
    final vc = _videoController;
    final videoReady = vc != null && vc.value.isInitialized;
    final showPlayButton = story.isVideo && (vc == null || !vc.value.isPlaying);
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.center,
      children: [
        // Fill the whole screen (cover), like a real story.
        if (videoReady)
          FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: vc.value.size.width,
              height: vc.value.size.height,
              child: VideoPlayer(vc),
            ),
          )
        else
          TDImage(
            photo: story.imageFile,
            fit: story.badge == null ? BoxFit.cover : BoxFit.contain,
            cornerRadius: 0,
            onFrame: () => _storyFrame(index, story),
          ),
        if (showPlayButton)
          Container(
            width: 70,
            height: 70,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            child: const AppIcon(
              HeroAppIcons.play,
              size: 30,
              color: Colors.white,
            ),
          ),
      ],
    );
  }

  Widget _storyBackdrop({required Widget child}) => MediaLoadingBackdrop(
    image: _senderPhoto?.miniThumb == null
        ? null
        : MemoryImage(_senderPhoto!.miniThumb!),
    seed: widget.chatId,
    child: child,
  );
}

/// Keep the personal link outside both the swipe detector and the photo so
/// the badge number and the QR code remain readable on narrow phones.
class BadgeStoryAction extends StatelessWidget {
  const BadgeStoryAction({
    super.key,
    required this.link,
    required this.caption,
    required this.compact,
    required this.onOpen,
  });
  final BadgeLink link;
  final String caption;
  final bool compact;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final body = caption
        .replaceAll(link.url, '')
        .replaceAll(link.url.substring(8), '')
        .trim();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Material(
          color: const Color(0xff202127),
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('badge-story-open'),
            onTap: onOpen,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.workspace_premium_rounded,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!compact &&
                              body.isNotEmpty &&
                              MediaQuery.textScalerOf(context).scale(16) <= 22)
                            Text(
                              body,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.footnote(Colors.white70),
                            ),
                          Flexible(
                            child: Text(
                              AppStrings.t(
                                link.personal
                                    ? AppStringKeys.communityPassportViewCard
                                    : 'badgeClaimDirect',
                              ),
                              style: AppTextStyle.bodyLarge(
                                Colors.white,
                                weight: AppTextWeight.semibold,
                              ),
                              maxLines: compact ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: Colors.white70,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
