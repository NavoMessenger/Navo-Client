//
//  video_player_host.dart
//
//  App-level video player host. Owns the desktop fullscreen panel (root
//  navigator), the in-app PiP overlay and the fullscreen/PiP/split mode
//  switching, fully decoupled from any chat view lifecycle. Callers (chat,
//  split pane, …) only hand over a `VideoSplitSession`.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../chat/video_player_view.dart';
import '../components/desktop.dart';
import '../components/navo_drag_feedback.dart';
import '../desktop_aux/desktop_aux_window_protocol.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'app_navigator.dart';
import 'independent_window_coordinator.dart';
import 'video_split_controller.dart';

class VideoPlayerHost extends ChangeNotifier {
  VideoPlayerHost._() {
    IndependentWindowCoordinator.instance.attachMobileSurfaceCloser(closeAll);
  }

  static final VideoPlayerHost instance = VideoPlayerHost._();

  VideoSplitSession? _fullscreenSession;
  bool _fullscreenOpen = false;
  BuildContext? _fullscreenRouteContext;
  OverlayEntry? _pipEntry;

  /// 当前全屏面板的会话（面板打开时随 `showFullscreen` 替换）。
  VideoSplitSession? get fullscreenSession => _fullscreenSession;

  bool get isFullscreenOpen => _fullscreenOpen;
  bool get isPictureInPictureOpen => _pipEntry != null;

  /// 打开应用级全屏面板（根导航器）。面板已开时原地替换会话，不重复推
  /// 路由；切换/退出聊天不会销毁面板，播放不中断。
  Future<void> showFullscreen(VideoSplitSession session) async {
    final ctx = appNavigatorKey.currentContext;
    final windows = IndependentWindowCoordinator.instance;
    if (isDesktopPlatform && windows.isDesktopBackend) {
      if (ctx == null || !ctx.mounted) return;
      if (_pipEntry != null) {
        VideoPiPController.instance.beginHandoff();
        closePictureInPicture();
      }
      // Do not wrap the player in ListenableBuilder/showAdaptiveMediaRoute on
      // desktop: the wrapper no longer implements DesktopAuxMediaLaunchable
      // and would silently fall through to the old main-window modal panel.
      await windows.openMedia(
        ctx,
        MediaSurfaceRequest(
          accountSlot: TdClient.shared.activeSlot,
          payload: DesktopMediaOpenRequest(
            title: session.title,
            sourceChatId: session.chatId,
            items: [
              DesktopMediaItem(
                kind: DesktopMediaKind.video,
                fileId: session.video.id,
                thumbnailFileId: session.thumb?.id,
                width: session.width,
                height: session.height,
                looping: session.messageContext?.message.isAnimation == true,
                muted: session.messageContext?.message.isAnimation == true,
                durationSeconds: session.videoDuration?.inSeconds ?? 0,
                messageId: session.messageId,
                sourceChatId: session.chatId,
              ),
            ],
          ),
        ),
      );
      return;
    }
    if (_fullscreenOpen) {
      _fullscreenSession = session;
      notifyListeners();
      return;
    }
    if (_pipEntry != null) {
      // 防御：全屏面板与 PiP 不同时并存。
      VideoPiPController.instance.beginHandoff();
      closePictureInPicture();
    }
    if (ctx == null) return;
    _fullscreenOpen = true;
    _fullscreenSession = session;
    notifyListeners();
    unawaited(
      showAdaptiveMediaRoute<void>(
        context: ctx,
        rootNavigator: true,
        maxWidthFraction: 0.86,
        maxHeightFraction: 0.9,
        builder: (routeContext) {
          _fullscreenRouteContext = routeContext;
          return ListenableBuilder(
            listenable: this,
            builder: (context, _) {
              final current = _fullscreenSession;
              if (current == null) return const SizedBox.shrink();
              return VideoPlayerView(
                key: ValueKey('fullscreen-${current.video.id}'),
                video: current.video,
                thumb: current.thumb,
                width: current.width,
                height: current.height,
                sourceChatId: current.chatId,
                messageId: current.messageId,
                videoDuration: current.videoDuration,
                messageContext: current.messageContext,
                onSwitchMode: (mode) =>
                    switchModeFromFullscreen(routeContext, current, mode),
              );
            },
          );
        },
      ).whenComplete(() {
        _fullscreenOpen = false;
        _fullscreenSession = null;
        _fullscreenRouteContext = null;
        notifyListeners();
      }),
    );
  }

  /// 关闭全屏面板（路由存在时弹掉，由 whenComplete 幂等清理状态）。
  void closeFullscreen() {
    if (!_fullscreenOpen) return;
    final ctx = _fullscreenRouteContext;
    _fullscreenOpen = false;
    _fullscreenSession = null;
    if (ctx != null && ctx.mounted) {
      unawaited(Navigator.of(ctx).maybePop());
    }
    notifyListeners();
  }

  /// 全屏路由内的模式切换（移动端聊天栈路由也复用此入口）。
  void switchModeFromFullscreen(
    BuildContext routeContext,
    VideoSplitSession session,
    VideoDisplayMode mode,
  ) {
    switch (mode) {
      case VideoDisplayMode.fullscreen:
        break;
      case VideoDisplayMode.pictureInPicture:
        showPictureInPicture(session);
        unawaited(_popRouteAfterPiPHandoff(routeContext));
        break;
      case VideoDisplayMode.split:
        VideoSplitController.instance.play(session);
        Navigator.of(routeContext).maybePop();
        break;
    }
  }

  /// 唯一的应用内画中画悬浮窗：会话替换沿用现有行为，残留会话自动重建。
  void showPictureInPicture(VideoSplitSession session) {
    final pip = VideoPiPController.instance;
    if (_pipEntry != null) {
      if (kDebugMode) {
        debugPrint(
          '[video-pip] overlay reuse video=${session.video.id} '
          'chat=${session.chatId}',
        );
      }
      pip.play(session);
      return;
    }
    if (pip.isOpen) {
      // 历史 bug 可能让会话残留却没有悬浮窗：重置后重建。
      if (kDebugMode) {
        debugPrint(
          '[video-pip] stale session; recreate video=${session.video.id}',
        );
      }
      pip.close();
    }
    final navigator = appNavigatorKey.currentState;
    final overlay = navigator?.overlay;
    if (navigator == null || overlay == null) {
      pip.close();
      return;
    }
    if (kDebugMode) {
      debugPrint(
        '[video-pip] overlay create video=${session.video.id} '
        'chat=${session.chatId}',
      );
    }
    pip.play(session);

    final ctx = navigator.context;
    final screen = MediaQuery.sizeOf(ctx);
    const margin = 16.0;
    var aspect = _sessionAspect(session);
    var boxWidth = (screen.width * 0.46).clamp(220.0, 360.0);
    var boxHeight = (boxWidth / aspect).clamp(130.0, 260.0);
    boxWidth = boxHeight * aspect;
    var displayedVideoId = session.video.id;
    var offset = Offset(
      screen.width - boxWidth - margin,
      screen.height - boxHeight - MediaQuery.paddingOf(ctx).bottom - 110,
    );

    Offset? dragOrigin;
    late final OverlayEntry entry;
    void close() {
      entry.remove();
      if (_pipEntry == entry) {
        _pipEntry = null;
      }
      if (pip.session?.video.id == displayedVideoId) {
        pip.close();
      }
    }

    entry = OverlayEntry(
      builder: (overlayContext) => StatefulBuilder(
        builder: (context, setOverlayState) {
          final media = MediaQuery.sizeOf(context);
          final padding = MediaQuery.paddingOf(context);

          /// 每次构建/拖拽/换源后都按当前屏幕重新夹紧：横屏创建的悬浮窗
          /// 在转回竖屏后不会留在屏幕外（否则“视频消失、声音还在”）。
          void fitToMedia() {
            final maxW = math.max(120.0, media.width - margin * 2);
            final maxH = math.max(
              96.0,
              media.height - padding.top - padding.bottom - margin * 2,
            );
            if (boxWidth > maxW || boxHeight > maxH) {
              final scale = math.min(maxW / boxWidth, maxH / boxHeight);
              if (scale < 1) {
                boxWidth *= scale;
                boxHeight *= scale;
              }
            }
            offset = Offset(
              offset.dx.clamp(
                margin,
                math.max(margin, media.width - boxWidth - margin),
              ),
              offset.dy.clamp(
                padding.top + margin,
                math.max(
                  padding.top + margin,
                  media.height - boxHeight - padding.bottom - margin,
                ),
              ),
            );
          }

          void syncSession(VideoSplitSession nextSession) {
            if (nextSession.video.id == displayedVideoId) return;
            displayedVideoId = nextSession.video.id;
            aspect = _sessionAspect(nextSession);
            boxHeight = (boxWidth / aspect).clamp(110.0, media.height * 0.72);
            boxWidth = boxHeight * aspect;
            fitToMedia();
          }

          void move(DragUpdateDetails details) {
            setOverlayState(() {
              offset += details.delta;
              fitToMedia();
            });
          }

          void resizeFromCorner(
            DragUpdateDetails details, {
            required int horizontalSign,
            required int verticalSign,
          }) {
            setOverlayState(() {
              final oldWidth = boxWidth;
              final oldHeight = boxHeight;
              final minW = math.min(180.0, media.width - margin * 2);
              final maxW = math.max(minW, media.width - margin * 2);
              final widthFromX = boxWidth + details.delta.dx * horizontalSign;
              final widthFromY =
                  boxWidth + details.delta.dy * verticalSign * aspect;
              final nextWidth =
                  (widthFromX - boxWidth).abs() > (widthFromY - boxWidth).abs()
                  ? widthFromX
                  : widthFromY;
              boxWidth = nextWidth.clamp(minW, maxW);
              boxHeight = boxWidth / aspect;
              if (boxHeight > media.height * 0.72) {
                boxHeight = media.height * 0.72;
                boxWidth = boxHeight * aspect;
              }
              if (boxHeight < 110) {
                boxHeight = 110;
                boxWidth = boxHeight * aspect;
              }
              if (horizontalSign < 0) {
                offset = offset.translate(oldWidth - boxWidth, 0);
              }
              if (verticalSign < 0) {
                offset = offset.translate(0, oldHeight - boxHeight);
              }
              fitToMedia();
            });
          }

          return AnimatedBuilder(
            animation: pip,
            builder: (context, _) {
              final currentSession = pip.session;
              if (currentSession == null) return const SizedBox.shrink();
              syncSession(currentSession);
              fitToMedia();
              return Positioned(
                left: offset.dx,
                top: offset.dy,
                width: boxWidth,
                height: boxHeight,
                child: Material(
                  type: MaterialType.transparency,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          onPanStart: (_) => dragOrigin = offset,
                          onPanUpdate: move,
                          onPanCancel: () => setOverlayState(() {
                            offset = dragOrigin ?? offset;
                            fitToMedia();
                          }),
                          onPanEnd: (_) => setOverlayState(() {
                            offset = navoSnapToEdges(
                              offset,
                              Rect.fromLTRB(
                                margin,
                                padding.top + margin,
                                math.max(
                                  margin,
                                  media.width - boxWidth - margin,
                                ),
                                math.max(
                                  padding.top + margin,
                                  media.height -
                                      boxHeight -
                                      padding.bottom -
                                      margin,
                                ),
                              ),
                            );
                          }),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                            child: VideoPlayerView(
                              key: ValueKey('pip-${currentSession.video.id}'),
                              video: currentSession.video,
                              thumb: currentSession.thumb,
                              width: currentSession.width,
                              height: currentSession.height,
                              videoDuration: currentSession.videoDuration,
                              presentation:
                                  VideoPlayerPresentation.pictureInPicture,
                              compactControls: true,
                              onClose: close,
                              sourceChatId: currentSession.chatId,
                              messageId: currentSession.messageId,
                              messageContext: currentSession.messageContext,
                              currentMode: VideoDisplayMode.pictureInPicture,
                              onSwitchMode: (mode) {
                                if (mode == VideoDisplayMode.pictureInPicture) {
                                  return;
                                }
                                // 先标记交接再关悬浮窗：旧悬浮窗播放器在
                                // dispose 前暂停并保留下载，避免与全屏/分屏
                                // 同时发声或重复下载。
                                pip.beginHandoff();
                                close();
                                switch (mode) {
                                  case VideoDisplayMode.pictureInPicture:
                                    break;
                                  case VideoDisplayMode.split:
                                    VideoSplitController.instance.play(
                                      currentSession,
                                    );
                                    break;
                                  case VideoDisplayMode.fullscreen:
                                    unawaited(showFullscreen(currentSession));
                                    break;
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                      _PiPCornerHandle(
                        alignment: Alignment.topLeft,
                        onDrag: (details) => resizeFromCorner(
                          details,
                          horizontalSign: -1,
                          verticalSign: -1,
                        ),
                      ),
                      _PiPCornerHandle(
                        alignment: Alignment.topRight,
                        onDrag: (details) => resizeFromCorner(
                          details,
                          horizontalSign: 1,
                          verticalSign: -1,
                        ),
                      ),
                      _PiPCornerHandle(
                        alignment: Alignment.bottomLeft,
                        onDrag: (details) => resizeFromCorner(
                          details,
                          horizontalSign: -1,
                          verticalSign: 1,
                        ),
                      ),
                      _PiPCornerHandle(
                        alignment: Alignment.bottomRight,
                        onDrag: (details) => resizeFromCorner(
                          details,
                          horizontalSign: 1,
                          verticalSign: 1,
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
    _pipEntry = entry;
    overlay.insert(entry);
  }

  void closePictureInPicture() {
    final entry = _pipEntry;
    _pipEntry = null;
    if (entry != null) {
      entry.remove();
    }
    if (VideoPiPController.instance.isOpen) {
      VideoPiPController.instance.close();
    }
  }

  /// 关闭全屏面板与 PiP（登出/应用根视图销毁时调用，幂等）。
  void closeAll() {
    closePictureInPicture();
    closeFullscreen();
  }

  /// 应用内画中画交接：先让原全屏播放器完成暂停/交接，再关掉全屏路由，
  /// 避免“暂停未完成即释放 → 音频继续、画面消失”的竞态。
  Future<void> _popRouteAfterPiPHandoff(BuildContext routeContext) async {
    await Future<void>.delayed(const Duration(milliseconds: 90));
    if (routeContext.mounted) {
      unawaited(Navigator.of(routeContext).maybePop());
    }
  }
}

double _sessionAspect(VideoSplitSession session) {
  return (session.width != null &&
          session.height != null &&
          session.width! > 0 &&
          session.height! > 0)
      ? session.width! / session.height!
      : 16 / 9;
}

class _PiPCornerHandle extends StatelessWidget {
  const _PiPCornerHandle({required this.alignment, required this.onDrag});

  final Alignment alignment;
  final GestureDragUpdateCallback onDrag;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: alignment.x < 0 ? -8 : null,
      right: alignment.x > 0 ? -8 : null,
      top: alignment.y < 0 ? -8 : null,
      bottom: alignment.y > 0 ? -8 : null,
      child: MouseRegion(
        cursor: alignment.x == alignment.y
            ? SystemMouseCursors.resizeUpLeftDownRight
            : SystemMouseCursors.resizeUpRightDownLeft,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanUpdate: onDrag,
          child: const SizedBox(width: 44, height: 44),
        ),
      ),
    );
  }
}
