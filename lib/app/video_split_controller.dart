//
//  video_split_controller.dart
//
//  Owns the single app-level video sibling pane. Starting another split video
//  replaces the current pane instead of stacking split routes.
//

import 'package:flutter/foundation.dart';

import '../tdlib/td_models.dart';

class VideoSplitSession {
  const VideoSplitSession({
    required this.chatId,
    required this.title,
    required this.video,
    this.thumb,
    this.width,
    this.height,
    this.messageId,
    this.videoDuration,
    this.messageContext,
  });

  final int chatId;
  final String title;
  final TdFileRef video;
  final TdFileRef? thumb;
  final int? width;
  final int? height;
  final int? messageId;
  final Duration? videoDuration;
  final VideoMessageContext? messageContext;
}

/// Read-only context displayed below a portrait mobile video.  It intentionally
/// carries a model snapshot rather than a chat view reference, so playback can
/// outlive the transcript that opened it.
class VideoMessageContext {
  const VideoMessageContext({required this.message, required this.chatTitle});

  final ChatMessage message;
  final String chatTitle;
}

class VideoSplitController extends ChangeNotifier {
  VideoSplitController._();

  static final VideoSplitController instance = VideoSplitController._();

  VideoSplitSession? _session;
  bool _handingOff = false;
  VideoSplitSession? get session => _session;
  bool get isOpen => _session != null;

  /// 分屏播放器即将被其它模式接管（全屏/画中画）。旧分屏播放器监听该
  /// 标志，在 dispose 前暂停并保留已下载数据，避免双播与重复下载。
  bool get isHandingOff => _handingOff;

  void play(VideoSplitSession session) {
    _handingOff = false;
    _session = session;
    notifyListeners();
  }

  void beginHandoff() {
    if (_handingOff || _session == null) return;
    _handingOff = true;
    notifyListeners();
  }

  void close() {
    if (_session == null && !_handingOff) return;
    _handingOff = false;
    _session = null;
    notifyListeners();
  }
}

class VideoPiPController extends ChangeNotifier {
  VideoPiPController._();

  static final VideoPiPController instance = VideoPiPController._();

  VideoSplitSession? _session;
  bool _handingOff = false;
  VideoSplitSession? get session => _session;
  bool get isOpen => _session != null;

  /// 悬浮窗即将被其它模式接管（全屏/分屏）。旧悬浮窗播放器监听该标志，
  /// 在 dispose 前暂停并保留已下载数据，避免双播与重复下载。
  bool get isHandingOff => _handingOff;

  void play(VideoSplitSession session) {
    _handingOff = false;
    _session = session;
    notifyListeners();
  }

  void beginHandoff() {
    if (_handingOff || _session == null) return;
    _handingOff = true;
    notifyListeners();
  }

  void close() {
    if (_session == null && !_handingOff) return;
    _handingOff = false;
    _session = null;
    notifyListeners();
  }
}
