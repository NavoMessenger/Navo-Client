//
//  music_player_controller.dart
//
//  App-wide music playback and the contextual system-glass mini player. The
//  controller owns music state so playback survives navigation out of the
//  shared-media screen.
//

import '../components/navo_drag_feedback.dart';
import 'dart:async';
import '../call/call_session_coordinator.dart';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:heroicons_flutter/heroicons_flutter.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_navigator.dart';
import '../app/navo_router.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/drawer_controller.dart' show TabBarVisibility;
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../platform/export_local_file.dart';
import '../settings/download_coordinator.dart';
import '../settings/download_manager_controller.dart'
    show DownloadKey, DownloadMediaKind;
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'audio_search_view.dart';
import 'voice_audio.dart';
import 'package:navo/components/navo_glass_components.dart';

const double _musicPlayerWideBreakpoint = AppMetric.desktopSplitMinShortSide;
const double _musicPlayerMaxCapsuleWidth = 460;

/// Phone bottom-tab layout (aligned with [MainTabView] non-split heuristic).
bool musicPlayerPhoneUsesFloatingTab({
  required bool desktopPlatform,
  required Size size,
}) {
  if (desktopPlatform) return false;
  return min(size.width, size.height) < _musicPlayerWideBreakpoint;
}

bool musicPlayerIsWideLayout(Size size) =>
    size.width >= _musicPlayerWideBreakpoint;

/// Extra bottom clearance above [SafeArea] for the contextual mini player.
double musicPlayerBaselineBottom({
  required bool desktopPlatform,
  required Size size,
  required bool chatSuppressed,
}) {
  if (!musicPlayerPhoneUsesFloatingTab(
    desktopPlatform: desktopPlatform,
    size: size,
  )) {
    return 0;
  }
  if (chatSuppressed) return 0;
  return AppMetric.floatingTabBarClearance;
}

double musicPlayerCapsuleWidth(double screenWidth) {
  if (screenWidth < _musicPlayerWideBreakpoint) return screenWidth;
  return min(_musicPlayerMaxCapsuleWidth, screenWidth - 48);
}

/// Width while freely positioned (dragged).
double musicPlayerFloatingWidth(
  double screenWidth, {
  required bool wideLayout,
}) {
  if (wideLayout) return musicPlayerCapsuleWidth(screenWidth);
  return min(_musicPlayerMaxCapsuleWidth, max(0.0, screenWidth - 16));
}

double musicPlayerQueueSheetHeight(double screenHeight) =>
    min(screenHeight * 0.58, 520.0);

/// Default top-left for the floating player when anchored to the bottom.
Offset musicPlayerDefaultOverlayOffset({
  required Size screen,
  required Size playerSize,
  required double baselineBottom,
  required bool wideLayout,
  required double capsuleWidth,
}) {
  final left = wideLayout
      ? max(8.0, screen.width - 16 - min(capsuleWidth, playerSize.width))
      : 8.0;
  final top = max(
    0.0,
    screen.height - (baselineBottom + 8) - playerSize.height,
  );
  return Offset(left, top);
}

/// Keeps the floating player fully on-screen above safe areas / tab clearance.
Offset musicPlayerClampOverlayOffset({
  required Offset offset,
  required Size screen,
  required EdgeInsets padding,
  required Size playerSize,
  required double baselineBottom,
}) {
  final minLeft = padding.left + 8;
  final maxLeft = screen.width - padding.right - 8 - playerSize.width;
  final minTop = padding.top + 8;
  final maxTop =
      screen.height - padding.bottom - baselineBottom - 8 - playerSize.height;
  return Offset(
    offset.dx.clamp(minLeft, max(minLeft, maxLeft)),
    offset.dy.clamp(minTop, max(minTop, maxTop)),
  );
}

enum MusicPlaybackMode { sequence, repeatOne, shuffle }

class MusicPlayerController extends ChangeNotifier {
  MusicPlayerController._() {
    _player.onFinished = _onFinished;
    _player.addListener(notifyListeners);
  }

  static final MusicPlayerController shared = MusicPlayerController._();

  final VoicePlayer _player = VoicePlayer();
  SharedPreferences? _prefs;
  int? _loadedSlot;

  ChatMessage? current;
  List<ChatMessage> queue = const [];
  List<ChatMessage> playlist = const [];
  MusicPlaybackMode mode = MusicPlaybackMode.sequence;
  bool hidden = true;
  bool collapsed = false;

  /// Top-left of the floating player; `null` keeps the default bottom anchor.
  Offset? overlayOffset;

  bool get hasTrack => current?.music?.file != null;
  bool get isVisible => hasTrack && !hidden;
  bool get isPlaying => _player.isPlaying;
  bool get isLoading => _player.isLoading;
  Duration get position => _player.position;
  Duration get total => _player.total;

  static const _overlayOffsetPrefsKey = 'navo.musicPlayer.overlayOffset.v1';

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _loadOverlayOffset();
    _loadPlaylistIfNeeded(force: true);
  }

  void setOverlayOffset(Offset? offset, {bool persist = true}) {
    if (overlayOffset == offset) {
      if (persist) _saveOverlayOffset();
      return;
    }
    overlayOffset = offset;
    notifyListeners();
    if (persist) _saveOverlayOffset();
  }

  void _loadOverlayOffset() {
    final raw = _prefs?.getString(_overlayOffsetPrefsKey)?.trim();
    if (raw == null || raw.isEmpty) {
      overlayOffset = null;
      return;
    }
    final parts = raw.split(',');
    if (parts.length != 2) {
      overlayOffset = null;
      return;
    }
    final dx = double.tryParse(parts[0]);
    final dy = double.tryParse(parts[1]);
    overlayOffset = (dx == null || dy == null) ? null : Offset(dx, dy);
    // Drop legacy edge-dock preference if present.
    final prefs = _prefs;
    if (prefs != null) {
      unawaited(prefs.remove('navo.musicPlayer.overlayDock.v1'));
    }
  }

  void _saveOverlayOffset() {
    final prefs = _prefs;
    if (prefs == null) return;
    final offset = overlayOffset;
    if (offset == null) {
      unawaited(prefs.remove(_overlayOffsetPrefsKey));
    } else {
      unawaited(
        prefs.setString(_overlayOffsetPrefsKey, '${offset.dx},${offset.dy}'),
      );
    }
  }

  bool isActive(TdFileRef? file) => _player.isActive(
    file,
    accountSlot: _loadedSlot ?? TdClient.shared.activeSlot,
  );

  bool isInPlaylist(ChatMessage message) {
    final fileId = message.music?.file?.id;
    return fileId != null &&
        playlist.any((item) => item.music?.file?.id == fileId);
  }

  bool addToPlaylist(ChatMessage message) {
    _loadPlaylistIfNeeded();
    final fileId = message.music?.file?.id;
    if (fileId == null) return false;
    if (playlist.any((item) => item.music?.file?.id == fileId)) {
      playlist = _dedupeMusic(playlist);
      _savePlaylist();
      notifyListeners();
      return false;
    }
    playlist = _dedupeMusic([...playlist, _playlistCopyOf(message)]);
    _savePlaylist();
    notifyListeners();
    return true;
  }

  bool togglePlaylist(ChatMessage message) {
    _loadPlaylistIfNeeded();
    if (isInPlaylist(message)) {
      removeFromPlaylist(message);
      return false;
    }
    return addToPlaylist(message);
  }

  void removeFromPlaylist(ChatMessage message) {
    final fileId = message.music?.file?.id;
    if (fileId == null) return;
    final wasCurrent = current?.music?.file?.id == fileId;
    playlist = _dedupeMusic(
      playlist.where((item) => item.music?.file?.id != fileId).toList(),
    );
    queue = queue.where((item) => item.music?.file?.id != fileId).toList();
    if (wasCurrent) _stopPlayback(clearCurrent: true);
    _savePlaylist();
    notifyListeners();
  }

  void clearPlaylist() {
    final currentFileId = current?.music?.file?.id;
    final removedCurrent =
        currentFileId != null &&
        playlist.any((item) => item.music?.file?.id == currentFileId);
    playlist = const [];
    queue = queue
        .where((item) => item.music?.file?.id == current?.music?.file?.id)
        .toList();
    if (removedCurrent) _stopPlayback(clearCurrent: true);
    _savePlaylist();
    notifyListeners();
  }

  void reorderPlaylist(int oldIndex, int newIndex) {
    _loadPlaylistIfNeeded();
    final items = _dedupeMusic(playlist);
    if (oldIndex < 0 || oldIndex >= items.length) return;
    final moved = items.removeAt(oldIndex);
    final target = newIndex.clamp(0, items.length);
    items.insert(target, moved);
    playlist = items;
    if (_usesPlaylistQueue) queue = items;
    _savePlaylist();
    notifyListeners();
  }

  void play(
    ChatMessage message, {
    List<ChatMessage> visibleQueue = const [],
    bool reveal = true,
  }) {
    final music = message.music;
    if (music?.file == null) return;
    _loadPlaylistIfNeeded();
    final nextQueue = _dedupeMusic(
      isInPlaylist(message) && playlist.isNotEmpty
          ? playlist.where((item) => item.music?.file != null).toList()
          : visibleQueue.where((item) => item.music?.file != null).toList(),
    );
    current = _playlistCopyOf(message);
    queue = nextQueue.isEmpty ? [current!] : nextQueue;
    if (reveal) {
      hidden = false;
      collapsed = true;
    }
    notifyListeners();
    unawaited(
      _player.toggleAudio(
        music!.file,
        chatId: message.chatId,
        messageId: message.id,
        accountSlot: _loadedSlot ?? TdClient.shared.activeSlot,
      ),
    );
  }

  void toggleCurrent() {
    final file = current?.music?.file;
    if (file == null) return;
    hidden = false;
    notifyListeners();
    unawaited(
      _player.toggleAudio(
        file,
        chatId: current?.chatId,
        messageId: current?.id,
        accountSlot: _loadedSlot ?? TdClient.shared.activeSlot,
      ),
    );
  }

  Future<({int added, int failed})> downloadVisibleQueue(
    BuildContext context,
  ) async {
    final slot = _loadedSlot ?? TdClient.shared.activeSlot;
    final source = playlist.isNotEmpty
        ? playlist
        : queue.isNotEmpty
        ? queue
        : [if (current != null) current!];
    var added = 0;
    var failed = 0;
    for (final message in _dedupeMusic(source)) {
      final music = message.music;
      final file = music?.file;
      if (file == null || file.id == 0) continue;
      final key = DownloadKey(slot, file.id);
      try {
        final record = await DownloadCoordinator.shared.prepareExport(
          fileId: file.id,
          kind: DownloadMediaKind.audio,
          accountSlot: slot,
          chatId: message.chatId,
          messageId: message.id,
          fileName: null,
        );
        if (!context.mounted) break;
        if (record.cachedPath == null ||
            !await DownloadCoordinator.shared.beginExport(key)) {
          failed++;
          continue;
        }
        final result = await exportLocalFile(
          context,
          path: record.cachedPath!,
          fileName: record.fileName ?? 'audio',
          mimeType: record.mimeType,
        );
        if (result.status == ExportLocalFileStatus.cancelled) {
          await DownloadCoordinator.shared.markExportCancelled(key);
          break;
        }
        if (result.status == ExportLocalFileStatus.exported) {
          await DownloadCoordinator.shared.markExportCompleted(
            key,
            exportedPath: result.location,
            exportedFileName: result.fileName,
          );
          added++;
        } else {
          await DownloadCoordinator.shared.markExportFailed(
            key,
            result.message ?? result.status.name,
          );
          failed++;
        }
      } catch (_) {
        failed++;
      }
    }
    return (added: added, failed: failed);
  }

  void next() => _playAdjacent(1, manual: true);

  void cycleMode() {
    mode = switch (mode) {
      MusicPlaybackMode.sequence => MusicPlaybackMode.repeatOne,
      MusicPlaybackMode.repeatOne => MusicPlaybackMode.shuffle,
      MusicPlaybackMode.shuffle => MusicPlaybackMode.sequence,
    };
    notifyListeners();
  }

  void collapse() {
    if (!hasTrack) return;
    hidden = false;
    collapsed = true;
    notifyListeners();
  }

  void expand() {
    if (!hasTrack) return;
    hidden = false;
    collapsed = false;
    notifyListeners();
  }

  void closeWidget() {
    _stopPlayback(clearCurrent: true);
    notifyListeners();
  }

  void _onFinished(int fileId) {
    if (CallSessionCoordinator.shared.occupied) return;
    if (current?.music?.file?.id != fileId) return;
    if (mode == MusicPlaybackMode.repeatOne) {
      final currentMessage = current;
      if (currentMessage != null) {
        play(currentMessage, visibleQueue: queue, reveal: false);
      }
      return;
    }
    _playAdjacent(1, manual: false);
  }

  void _playAdjacent(int delta, {required bool manual}) {
    final active = current;
    final playable = queue.where((item) => item.music?.file != null).toList();
    if (active == null || playable.isEmpty) return;
    if (mode == MusicPlaybackMode.shuffle && playable.length > 1) {
      final activeFileId = active.music?.file?.id;
      final choices = playable
          .where((item) => item.music?.file?.id != activeFileId)
          .toList();
      play(
        choices[Random().nextInt(choices.length)],
        visibleQueue: playable,
        reveal: manual,
      );
      return;
    }
    final index = playable.indexWhere(
      (item) => item.music?.file?.id == active.music?.file?.id,
    );
    if (index < 0) return;
    final nextIndex = index + delta;
    if (nextIndex < 0 || nextIndex >= playable.length) {
      if (!manual) return;
      play(playable.first, visibleQueue: playable, reveal: manual);
      return;
    }
    play(playable[nextIndex], visibleQueue: playable, reveal: manual);
  }

  String get _playlistPrefsKey =>
      'navo.musicPlaylist.v1.${TdClient.shared.activeSlot}';

  String get _legacyPlaylistPrefsKey =>
      'mithka.musicPlaylist.v1.${TdClient.shared.activeSlot}';

  void _loadPlaylistIfNeeded({bool force = false}) {
    final prefs = _prefs;
    final slot = TdClient.shared.activeSlot;
    if (prefs == null || (!force && _loadedSlot == slot)) return;
    _loadedSlot = slot;
    var rawItems = prefs.getStringList(_playlistPrefsKey);
    if (rawItems == null) {
      rawItems = prefs.getStringList(_legacyPlaylistPrefsKey);
      if (rawItems != null) {
        prefs.setStringList(_playlistPrefsKey, rawItems);
      }
    }
    rawItems ??= const <String>[];
    playlist = _dedupeMusic(
      rawItems.map(_messageFromPlaylistJson).whereType<ChatMessage>().toList(),
    );
    if (rawItems.length != playlist.length) _savePlaylist();
    notifyListeners();
  }

  void _savePlaylist() {
    final prefs = _prefs;
    if (prefs == null) return;
    playlist = _dedupeMusic(playlist);
    unawaited(
      prefs.setStringList(
        _playlistPrefsKey,
        playlist.map((message) => jsonEncode(_messageToJson(message))).toList(),
      ),
    );
  }

  void _stopPlayback({required bool clearCurrent}) {
    unawaited(_player.stop());
    hidden = true;
    collapsed = false;
    if (clearCurrent) {
      current = null;
      queue = const [];
    }
  }

  bool get _usesPlaylistQueue {
    if (queue.length != playlist.length) return false;
    final queueIds = queue.map((item) => item.music?.file?.id).toSet();
    final playlistIds = playlist.map((item) => item.music?.file?.id).toSet();
    return queueIds.length == playlistIds.length &&
        queueIds.containsAll(playlistIds);
  }

  List<ChatMessage> _dedupeMusic(List<ChatMessage> items) {
    final seen = <int>{};
    final unique = <ChatMessage>[];
    for (final item in items) {
      final fileId = item.music?.file?.id;
      if (fileId != null && seen.add(fileId)) unique.add(item);
    }
    return unique;
  }

  ChatMessage _playlistCopyOf(ChatMessage message) {
    return ChatMessage(
      id: message.id,
      isOutgoing: message.isOutgoing,
      text: '',
      date: message.date,
      chatId: message.chatId,
      senderName: message.senderName,
      music: message.music,
    );
  }

  Map<String, dynamic> _messageToJson(ChatMessage message) {
    final music = message.music!;
    return {
      'message_id': message.id,
      'chat_id': message.chatId,
      'date': message.date,
      'source_title': message.senderName,
      'file_id': music.file!.id,
      'cover_id': music.cover?.id,
      'title': music.title,
      'performer': music.performer,
      'duration': music.duration,
    };
  }

  ChatMessage? _messageFromPlaylistJson(String raw) {
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      final fileId = _jsonInt(json['file_id']);
      if (fileId == null || fileId <= 0) return null;
      final coverId = _jsonInt(json['cover_id']);
      final title = (json['title'] as String?)?.trim();
      final performer = (json['performer'] as String?)?.trim();
      return ChatMessage(
        id: _jsonInt(json['message_id']) ?? 0,
        isOutgoing: false,
        text: '',
        date: _jsonInt(json['date']) ?? 0,
        chatId: _jsonInt(json['chat_id']),
        senderName: (json['source_title'] as String?)?.trim(),
        music: MessageMusic(
          title: title == null || title.isEmpty
              ? AppStrings.t(AppStringKeys.profileDetailMusic)
              : title,
          performer: performer == null || performer.isEmpty ? null : performer,
          cover: coverId == null || coverId <= 0
              ? null
              : TdFileRef(id: coverId),
          file: TdFileRef(id: fileId),
          duration: _jsonInt(json['duration']) ?? 0,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  int? _jsonInt(Object? value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value);
    return null;
  }
}

class GlobalMusicPlayerOverlay extends StatefulWidget {
  const GlobalMusicPlayerOverlay({super.key});

  @override
  State<GlobalMusicPlayerOverlay> createState() =>
      _GlobalMusicPlayerOverlayState();
}

class _GlobalMusicPlayerOverlayState extends State<GlobalMusicPlayerOverlay> {
  TabBarVisibility? _tabBar;
  final _playerKey = GlobalKey();
  var _dragging = false;
  Offset? _dragOrigin;

  @override
  void initState() {
    super.initState();
    _attachTabBar();
  }

  @override
  void dispose() {
    _tabBar?.removeListener(_onTabBarChanged);
    super.dispose();
  }

  void _onTabBarChanged() {
    if (mounted) setState(() {});
  }

  void _attachTabBar() {
    final next = TabBarVisibility.instance;
    if (identical(_tabBar, next)) return;
    _tabBar?.removeListener(_onTabBarChanged);
    _tabBar = next;
    _tabBar?.addListener(_onTabBarChanged);
  }

  /// Phone bottom-tab layout (same heuristic as [MainTabView] non-split).
  bool _isWideLayout(Size size) => musicPlayerIsWideLayout(size);

  /// Baseline bottom inset: safe area is handled by child [SafeArea]; this is
  /// extra clearance for the bottom tab bar when it is visible.
  double _baselineBottom(Size size) {
    final tabBar = _tabBar ?? TabBarVisibility.instance;
    return musicPlayerBaselineBottom(
      desktopPlatform: isDesktopPlatform,
      size: size,
      chatSuppressed: tabBar?.isChatSuppressed == true,
    );
  }

  Size _playerSize(Size screen, bool wide, double floatingWidth) {
    final controller = MusicPlayerController.shared;
    final box = _playerKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) return box.size;
    // Expanded panel is taller than the mini bar — use a safer fallback so
    // clamp does not leave the bottom edge off-screen.
    final height = controller.collapsed ? 64.0 : 128.0;
    return Size(floatingWidth, height);
  }

  void _beginDrag(
    Size screen,
    double baseline,
    bool wide,
    double floatingWidth,
  ) {
    final controller = MusicPlayerController.shared;
    if (controller.overlayOffset != null) return;
    final playerSize = _playerSize(screen, wide, floatingWidth);
    controller.setOverlayOffset(
      musicPlayerDefaultOverlayOffset(
        screen: screen,
        playerSize: playerSize,
        baselineBottom: baseline,
        wideLayout: wide,
        capsuleWidth: floatingWidth,
      ),
      persist: false,
    );
  }

  void _onPanUpdate(
    DragUpdateDetails details, {
    required Size screen,
    required EdgeInsets padding,
    required double baseline,
    required bool wide,
    required double floatingWidth,
  }) {
    final controller = MusicPlayerController.shared;
    _beginDrag(screen, baseline, wide, floatingWidth);
    final current = controller.overlayOffset;
    if (current == null) return;
    final playerSize = _playerSize(screen, wide, floatingWidth);
    controller.setOverlayOffset(
      musicPlayerClampOverlayOffset(
        offset: current + details.delta,
        screen: screen,
        padding: padding,
        playerSize: playerSize,
        baselineBottom: baseline,
      ),
      persist: false,
    );
  }

  void _onPanEnd({
    required Size screen,
    required EdgeInsets padding,
    required double baseline,
    required bool wide,
    required double floatingWidth,
  }) {
    final controller = MusicPlayerController.shared;
    final current = controller.overlayOffset;
    if (current == null) {
      _dragging = false;
      return;
    }
    final playerSize = _playerSize(screen, wide, floatingWidth);
    final clamped = musicPlayerClampOverlayOffset(
      offset: current,
      screen: screen,
      padding: padding,
      playerSize: playerSize,
      baselineBottom: baseline,
    );
    final low = musicPlayerClampOverlayOffset(
      offset: Offset.zero,
      screen: screen,
      padding: padding,
      playerSize: playerSize,
      baselineBottom: baseline,
    );
    final high = musicPlayerClampOverlayOffset(
      offset: Offset(screen.width, screen.height),
      screen: screen,
      padding: padding,
      playerSize: playerSize,
      baselineBottom: baseline,
    );
    setState(() => _dragging = false);
    controller.setOverlayOffset(
      navoSnapToEdges(clamped, Rect.fromPoints(low, high)),
    );
  }

  void _reclampAfterLayout({
    required Size screen,
    required EdgeInsets padding,
    required double baseline,
    required bool wide,
    required double floatingWidth,
  }) {
    if (_dragging) return;
    final controller = MusicPlayerController.shared;
    final current = controller.overlayOffset;
    if (current == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _dragging) return;
      final playerSize = _playerSize(screen, wide, floatingWidth);
      final clamped = musicPlayerClampOverlayOffset(
        offset: current,
        screen: screen,
        padding: padding,
        playerSize: playerSize,
        baselineBottom: baseline,
      );
      if (clamped != controller.overlayOffset) {
        controller.setOverlayOffset(clamped);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _attachTabBar();
    final controller = MusicPlayerController.shared;
    return Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            if (!controller.isVisible) return const SizedBox.shrink();
            final size = MediaQuery.sizeOf(context);
            final padding = MediaQuery.paddingOf(context);
            final width = size.width;
            final wide = _isWideLayout(size);
            final baseline = _baselineBottom(size);
            final floatingWidth = musicPlayerFloatingWidth(
              width,
              wideLayout: wide,
            );
            final offset = controller.overlayOffset;
            _reclampAfterLayout(
              screen: size,
              padding: padding,
              baseline: baseline,
              wide: wide,
              floatingWidth: floatingWidth,
            );
            final player = KeyedSubtree(
              key: _playerKey,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) {
                  _dragOrigin = controller.overlayOffset;
                  _dragging = true;
                  _beginDrag(size, baseline, wide, floatingWidth);
                },
                onPanUpdate: (details) => _onPanUpdate(
                  details,
                  screen: size,
                  padding: padding,
                  baseline: baseline,
                  wide: wide,
                  floatingWidth: floatingWidth,
                ),
                onPanEnd: (_) => _onPanEnd(
                  screen: size,
                  padding: padding,
                  baseline: baseline,
                  wide: wide,
                  floatingWidth: floatingWidth,
                ),
                onPanCancel: () {
                  setState(() => _dragging = false);
                  controller.setOverlayOffset(_dragOrigin, persist: false);
                },
                child: AnimatedSwitcher(
                  duration: _dragging
                      ? Duration.zero
                      : AppMotion.duration(context, AppDuration.fast),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: controller.collapsed
                      ? _CollapsedMusicPlayer(
                          key: const ValueKey('music-mini-player'),
                          controller: controller,
                        )
                      : _ExpandedMusicPlayer(
                          key: const ValueKey('music-expanded-player'),
                          controller: controller,
                        ),
                ),
              ),
            );
            return Stack(
              children: [
                if (offset != null)
                  Positioned(
                    left: offset.dx,
                    top: offset.dy,
                    width: floatingWidth,
                    child: player,
                  )
                else
                  Positioned(
                    left: wide ? null : 8,
                    right: wide ? 16 : 8,
                    bottom: baseline + 8,
                    width: wide ? musicPlayerCapsuleWidth(width) : null,
                    child: player,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ExpandedMusicPlayer extends StatelessWidget {
  const _ExpandedMusicPlayer({super.key, required this.controller});

  final MusicPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final message = controller.current;
    final music = message?.music;
    if (message == null || music == null) return const SizedBox.shrink();
    final total = controller.total.inMilliseconds > 0
        ? controller.total
        : Duration(seconds: music.duration);
    final fraction = total.inMilliseconds > 0
        ? (controller.position.inMilliseconds / total.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final subtitle = [
      if ((music.performer ?? '').trim().isNotEmpty) music.performer!.trim(),
      if (total.inSeconds > 0)
        '${_duration(controller.position.inSeconds)} / ${_duration(total.inSeconds)}',
    ].join(' · ');
    return SafeArea(
      top: false,
      child: glassSurface(
        semantic: GlassSemantic.control,
        blur: GlassBlur.thick,
        showShadow: true,
        borderRadius: BorderRadius.circular(AppRadius.card + 4),
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
        child: NavoSharedIconGlass(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _MusicCover(music: music, size: 54),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _openOriginal(message),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _musicName(music),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.body(
                              c.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                          if (subtitle.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption(c.textTertiary),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  _MiniButton(
                    tooltip: AppStrings.t(AppStringKeys.musicPlayerClose),
                    onTap: controller.closeWidget,
                    child: AppIcon(
                      HeroAppIcons.xmark,
                      size: 18,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 3,
                  backgroundColor: c.searchFill,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    context.colors.action,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _MiniButton(
                    tooltip: _modeLabel(controller.mode),
                    onTap: controller.cycleMode,
                    child: _modeIconWidget(
                      controller.mode,
                      size: 20,
                      color: controller.mode == MusicPlaybackMode.sequence
                          ? c.textSecondary
                          : context.colors.action,
                    ),
                  ),
                  _MiniButton(
                    tooltip: controller.isPlaying
                        ? AppStrings.t(AppStringKeys.musicPlayerPause)
                        : AppStrings.t(AppStringKeys.musicPlayerPlay),
                    onTap: controller.toggleCurrent,
                    child: controller.isLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator.adaptive(
                              strokeWidth: 2,
                            ),
                          )
                        : AppIcon(
                            controller.isPlaying
                                ? HeroAppIcons.pause
                                : HeroAppIcons.play,
                            size: 22,
                            color: c.textPrimary,
                          ),
                  ),
                  _MiniButton(
                    tooltip: AppStrings.t(AppStringKeys.musicPlayerNextTrack),
                    onTap: controller.next,
                    child: AppIcon(
                      const AppIconData(HeroiconsOutline.forward),
                      size: 21,
                      color: c.textPrimary,
                    ),
                  ),
                  _MiniButton(
                    tooltip: AppStrings.t(
                      AppStringKeys.musicPlayerShowPlaylist,
                    ),
                    onTap: () => _showMusicQueue(context, controller),
                    child: AppIcon(
                      HeroAppIcons.listCheck,
                      size: 21,
                      color: c.textPrimary,
                    ),
                  ),
                  _MiniButton(
                    tooltip: AppStrings.t(AppStringKeys.musicPlayerClose),
                    onTap: controller.collapse,
                    child: AppIcon(
                      HeroAppIcons.chevronDown,
                      size: 19,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollapsedMusicPlayer extends StatelessWidget {
  const _CollapsedMusicPlayer({super.key, required this.controller});

  final MusicPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final message = controller.current;
    final music = message?.music;
    if (message == null || music == null) return const SizedBox.shrink();
    return SafeArea(
      top: false,
      child: glassSurface(
        semantic: GlassSemantic.control,
        showShadow: true,
        borderRadius: BorderRadius.circular(AppRadius.card + 2),
        padding: const EdgeInsets.fromLTRB(8, 7, 6, 7),
        child: NavoActionRow(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: controller.expand,
              child: _MusicCover(music: music, size: 44),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: controller.expand,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _musicName(music),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.callout(
                        c.textPrimary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      (music.performer ?? '').trim().isNotEmpty
                          ? music.performer!.trim()
                          : message.senderName ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.tiny(c.textTertiary),
                    ),
                  ],
                ),
              ),
            ),
            _MiniButton(
              tooltip: controller.isPlaying
                  ? AppStrings.t(AppStringKeys.musicPlayerPause)
                  : AppStrings.t(AppStringKeys.musicPlayerPlay),
              onTap: controller.toggleCurrent,
              child: AppIcon(
                controller.isPlaying ? HeroAppIcons.pause : HeroAppIcons.play,
                size: 20,
                color: c.textPrimary,
              ),
            ),
            _MiniButton(
              tooltip: AppStrings.t(AppStringKeys.musicPlayerNextTrack),
              onTap: controller.next,
              child: AppIcon(
                const AppIconData(HeroiconsOutline.forward),
                size: 20,
                color: c.textPrimary,
              ),
            ),
            _MiniButton(
              tooltip: AppStrings.t(AppStringKeys.musicPlayerClose),
              onTap: controller.closeWidget,
              child: AppIcon(
                HeroAppIcons.xmark,
                size: 18,
                color: c.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MusicCover extends StatelessWidget {
  const _MusicCover({required this.music, required this.size});

  final MessageMusic music;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size <= 46 ? 8 : 12),
      child: SizedBox(
        width: size,
        height: size,
        child: music.cover != null
            ? TDImage(photo: music.cover)
            : Container(
                alignment: Alignment.center,
                color: context.colors.action.withValues(alpha: 0.14),
                child: AppIcon(
                  HeroAppIcons.music,
                  size: size * 0.46,
                  color: context.colors.action,
                ),
              ),
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  final String tooltip;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 38,
      height: 38,
      child: NavoGlassIconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: child,
      ),
    );
  }
}

void _showMusicQueue(BuildContext context, MusicPlayerController controller) {
  final navigatorContext = appNavigatorKey.currentContext;
  if (navigatorContext == null) return;
  showGlassSheet<void>(
    context: navigatorContext,
    useRootNavigator: true,
    scrollMode: OverlayScrollMode.content,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setSheetState) {
        final c = sheetContext.colors;
        final queue = controller.playlist;
        final sheetHeight = musicPlayerQueueSheetHeight(
          MediaQuery.sizeOf(sheetContext).height,
        );
        return SafeArea(
          top: false,
          child: SizedBox(
            height: sheetHeight,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(
                          AppStringKeys.musicPlayerQueueTitleWithCount,
                          {'value1': queue.length},
                        ),
                        style: AppTextStyle.bodyLarge(
                          c.textPrimary,
                          weight: AppTextWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                controller.cycleMode();
                                setSheetState(() {});
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    _modeIconWidget(
                                      controller.mode,
                                      size: 17,
                                      color: c.textSecondary,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      _modeLabel(controller.mode),
                                      style: AppTextStyle.footnote(
                                        c.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          _SheetIcon(
                            icon: HeroAppIcons.download,
                            tooltip: AppStrings.t(
                              AppStringKeys.musicPlayerDownload,
                            ),
                            onTap: queue.isEmpty && controller.current == null
                                ? null
                                : () async {
                                    showToast(
                                      sheetContext,
                                      AppStringKeys.downloadManagerAdded,
                                    );
                                    final result = await controller
                                        .downloadVisibleQueue(sheetContext);
                                    if (!sheetContext.mounted) return;
                                    if (result.added == 0 &&
                                        result.failed == 0) {
                                      return;
                                    }
                                    showToast(
                                      sheetContext,
                                      result.failed > 0 && result.added == 0
                                          ? AppStringKeys
                                                .fileDetailDownloadFailed
                                          : AppStringKeys
                                                .downloadManagerSavedToDevice,
                                    );
                                  },
                          ),
                          _SheetIcon(
                            icon: HeroAppIcons.plus,
                            tooltip: AppStrings.t(AppStringKeys.musicPlayerAdd),
                            onTap: () =>
                                _openMusicSearch(sheetContext, controller),
                          ),
                          _SheetIcon(
                            icon: HeroAppIcons.trash,
                            tooltip: AppStrings.t(
                              AppStringKeys.musicPlayerClear,
                            ),
                            dimWhenDisabled: true,
                            onTap: queue.isEmpty
                                ? null
                                : () {
                                    controller.clearPlaylist();
                                    setSheetState(() {});
                                  },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: queue.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(20, 40, 20, 42),
                          child: Text(
                            AppStrings.t(
                              AppStringKeys.musicPlayerEmptyPlaylist,
                            ),
                            style: AppTextStyle.callout(c.textTertiary),
                          ),
                        )
                      : ReorderableListView.builder(
                          proxyDecorator: navoReorderProxy,
                          buildDefaultDragHandles: false,
                          shrinkWrap: true,
                          padding: EdgeInsets.only(
                            bottom:
                                4 + MediaQuery.of(sheetContext).padding.bottom,
                          ),
                          itemCount: queue.length,
                          onReorderItem: (oldIndex, newIndex) {
                            controller.reorderPlaylist(oldIndex, newIndex);
                            setSheetState(() {});
                          },
                          itemBuilder: (context, index) => _QueueRow(
                            key: ValueKey(
                              'music-queue-${queue[index].music?.file?.id ?? queue[index].id}',
                            ),
                            index: index,
                            message: queue[index],
                            controller: controller,
                            onRemove: () {
                              controller.removeFromPlaylist(queue[index]);
                              setSheetState(() {});
                            },
                          ),
                        ),
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 4, bottom: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _PlaylistDot(active: true),
                      _PlaylistDot(active: false),
                      _PlaylistDot(active: false),
                    ],
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(sheetContext).pop(),
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: c.divider, width: 0.5),
                      ),
                    ),
                    child: Text(
                      AppStrings.t(AppStringKeys.musicPlayerClose),
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<void> _openMusicSearch(
  BuildContext sheetContext,
  MusicPlayerController controller,
) async {
  final rootContext = appNavigatorKey.currentContext;
  if (rootContext == null) return;
  Navigator.of(sheetContext).pop();
  final picked = await NavoRouter.pushPage<(int, ChatMessage)>(
    rootContext,
    const AudioSearchView(selectOnly: true),
  );
  if (picked == null) return;
  final sourceChatId = picked.$1;
  final message = picked.$2;
  final added = controller.addToPlaylist(
    ChatMessage(
      id: message.id,
      isOutgoing: message.isOutgoing,
      text: '',
      date: message.date,
      chatId: sourceChatId,
      senderName: message.senderName,
      music: message.music,
    ),
  );
  if (rootContext.mounted) {
    showToast(
      rootContext,
      added
          ? AppStrings.t(AppStringKeys.musicPlayerAddedToPlaylist)
          : AppStrings.t(AppStringKeys.musicPlayerAlreadyInPlaylist),
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.index,
    required this.message,
    required this.controller,
    required this.onRemove,
  });

  final int index;
  final ChatMessage message;
  final MusicPlayerController controller;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final music = message.music;
    if (music == null) return const SizedBox.shrink();
    final active = controller.current?.music?.file?.id == music.file?.id;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Navigator.of(context).pop();
        controller.play(message, visibleQueue: controller.playlist);
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 8, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _musicName(music),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(
                      active ? context.colors.action : c.textPrimary,
                      weight: active
                          ? AppTextWeight.semibold
                          : AppTextWeight.medium,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      if ((music.performer ?? '').trim().isNotEmpty)
                        music.performer!.trim(),
                      _duration(music.duration),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.tiny(c.textTertiary),
                  ),
                ],
              ),
            ),
            if (active)
              AppIcon(
                controller.isPlaying ? HeroAppIcons.pause : HeroAppIcons.play,
                size: 16,
                color: context.colors.action,
              ),
            ReorderableDelayedDragStartListener(
              index: index,
              child: SizedBox(
                width: 30,
                height: 30,
                child: AppIcon(
                  HeroAppIcons.bars,
                  size: 15,
                  color: c.textTertiary,
                ),
              ),
            ),
            SizedBox(
              width: 30,
              height: 30,
              child: NavoGlassIconButton(
                tooltip: AppStrings.t(
                  AppStringKeys.musicPlayerRemoveFromPlaylist,
                ),
                padding: EdgeInsets.zero,
                onPressed: onRemove,
                icon: AppIcon(
                  HeroAppIcons.xmark,
                  size: 14,
                  color: c.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetIcon extends StatelessWidget {
  const _SheetIcon({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.dimWhenDisabled = false,
  });

  final AppIconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool dimWhenDisabled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      width: 34,
      height: 30,
      child: NavoGlassIconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: AppIcon(
          icon,
          size: 17,
          color: onTap == null && dimWhenDisabled
              ? c.textTertiary.withValues(alpha: 0.42)
              : c.textTertiary,
        ),
      ),
    );
  }
}

class _PlaylistDot extends StatelessWidget {
  const _PlaylistDot({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: active ? 5 : 4,
      height: active ? 5 : 4,
      margin: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: active
            ? context.colors.action
            : context.colors.textTertiary.withValues(alpha: 0.35),
        shape: BoxShape.circle,
      ),
    );
  }
}

void _openOriginal(ChatMessage message) {
  final chatId = message.chatId;
  if (chatId == null || chatId == 0 || message.id == 0) return;
  NavoRouter.openChatGlobally(
    NavoChatTarget(
      chatId: chatId,
      title: message.senderName ?? '',
      messageId: message.id,
    ),
  );
}

String _musicName(MessageMusic music) {
  final title = music.title.trim().replaceAll('\n', ' ');
  final performer = (music.performer ?? '').trim().replaceAll('\n', ' ');
  if (title.isNotEmpty) return title;
  if (performer.isNotEmpty) return performer;
  return AppStrings.t(AppStringKeys.profileDetailMusic);
}

String _duration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

Widget _modeIconWidget(
  MusicPlaybackMode mode, {
  required double size,
  required Color color,
}) {
  return switch (mode) {
    MusicPlaybackMode.sequence => AppIcon(
      HeroAppIcons.arrowsRotate,
      size: size,
      color: color,
    ),
    MusicPlaybackMode.repeatOne => _RepeatOneGlyph(size: size, color: color),
    MusicPlaybackMode.shuffle => _ShuffleGlyph(size: size, color: color),
  };
}

class _RepeatOneGlyph extends StatelessWidget {
  const _RepeatOneGlyph({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AppIcon(HeroAppIcons.arrowsRotate, size: size, color: color),
          Transform.translate(
            offset: Offset(size * 0.12, size * 0.06),
            child: Text(
              '1',
              style: TextStyle(
                inherit: false,
                fontSize: size * 0.44,
                height: 1,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShuffleGlyph extends StatelessWidget {
  const _ShuffleGlyph({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _ShuffleGlyphPainter(color)),
    );
  }
}

class _ShuffleGlyphPainter extends CustomPainter {
  const _ShuffleGlyphPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.1).clamp(1.6, 2.4)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final arrow = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final upper = Path()
      ..moveTo(size.width * 0.1, size.height * 0.3)
      ..cubicTo(
        size.width * 0.34,
        size.height * 0.3,
        size.width * 0.42,
        size.height * 0.7,
        size.width * 0.68,
        size.height * 0.7,
      );
    final lower = Path()
      ..moveTo(size.width * 0.1, size.height * 0.7)
      ..cubicTo(
        size.width * 0.34,
        size.height * 0.7,
        size.width * 0.42,
        size.height * 0.3,
        size.width * 0.68,
        size.height * 0.3,
      );
    canvas.drawPath(upper, stroke);
    canvas.drawPath(lower, stroke);
    _drawArrow(
      canvas,
      arrow,
      Offset(size.width * 0.9, size.height * 0.7),
      size,
    );
    _drawArrow(
      canvas,
      arrow,
      Offset(size.width * 0.9, size.height * 0.3),
      size,
    );
  }

  void _drawArrow(Canvas canvas, Paint paint, Offset tip, Size size) {
    final head = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - size.width * 0.22, tip.dy - size.height * 0.14)
      ..lineTo(tip.dx - size.width * 0.22, tip.dy + size.height * 0.14)
      ..close();
    canvas.drawPath(head, paint);
  }

  @override
  bool shouldRepaint(covariant _ShuffleGlyphPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

String _modeLabel(MusicPlaybackMode mode) {
  return AppStrings.t(switch (mode) {
    MusicPlaybackMode.sequence => AppStringKeys.musicPlayerModeSequence,
    MusicPlaybackMode.repeatOne => AppStringKeys.musicPlayerModeRepeatOne,
    MusicPlaybackMode.shuffle => AppStringKeys.musicPlayerModeShuffle,
  });
}
