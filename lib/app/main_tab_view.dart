//
//  main_tab_view.dart
//
//  Adaptive tab shell with independent navigation stacks, a liquid-glass
//  mobile tab bar, fixed desktop glass sidebar, and an account panel.
//

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/client/notification_inbox.dart';
import '../desktop/desktop_status_tray.dart';
import '../settings/app_lock_controller.dart';
import '../call/call_manager.dart';
import '../call/call_screen.dart';
import '../call/call_session_coordinator.dart';
import '../call/group/group_call_manager.dart';
import '../call/group/group_call_store.dart';
import '../call/group/group_call_ui.dart';
import '../call/tgcalls_media_engine.dart';
import '../channels/dms_chat_detection.dart';
import '../channels/forum_topic_controller.dart';
import '../channels/topic_chat_view.dart';
import '../chat/chat_view.dart';
import '../chat/video_player_orientation.dart';
import '../chat/video_player_view.dart';
import '../chats/chat_list_view.dart';
import '../chats/saved_messages_tab_root.dart';
import '../community_passport/badge_nft_notices.dart';
import '../community_passport/community_passport_views.dart'
    show BadgeCenterView, openBadgeTransfers;
import '../components/app_icons.dart';
import '../components/compact_dock_icon.dart';
import '../components/desktop.dart';
import '../components/drawer_controller.dart' as dc;
import '../components/glass_popup_menu.dart';
import '../components/navo_glass_components.dart';
import '../components/scroll_edge_frost.dart';
import '../components/ui_components.dart';
import '../desktop_aux/desktop_aux_window_protocol.dart';
import '../l10n/app_localizations.dart';
import '../profile/profile_view.dart';
import '../settings/bottom_shortcuts_editor.dart';
import '../settings/topic_group_display_mode.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import '../update/update_view.dart';
import 'app_chrome_layout.dart';
import 'app_review_prompt.dart';
import 'app_shutdown.dart';
import 'bottom_tab_destinations.dart';
import 'branch_motion.dart';
import 'independent_window_coordinator.dart';
import 'main_tab_navigation_controller.dart';
import 'memory_budget_controller.dart';
import 'navo_router.dart';
import 'split_layout.dart';
import 'transition_coordinator.dart';
import 'unread_badge_model.dart';
import 'video_player_host.dart';
import 'video_split_controller.dart';

export 'unread_badge_model.dart' show UnreadBadgeModel;

class MainTabView extends StatefulWidget {
  const MainTabView({
    super.key,
    required this.navigationShell,
    required this.routeState,
  });

  final StatefulNavigationShell navigationShell;
  final GoRouterState routeState;

  @override
  State<MainTabView> createState() => _MainTabViewState();
}

class _MainTabViewState extends _MainRootViewState<MainTabView> {
  @override
  bool get showCallOverlay => true;
}

abstract class _MainRootViewState<T extends StatefulWidget> extends State<T> {
  bool get showCallOverlay => false;

  late final MainTabNavigationController _nav = MainTabNavigationController();
  int _chatOpenGeneration = 0;
  late final dc.TabBarVisibility _tabBar = dc.TabBarVisibility();
  late final CallManager _calls = CallManager()..start();
  late final ChatListController _chatListController = ChatListController();
  final VideoSplitController _videoSplit = VideoSplitController.instance;

  String get _selection =>
      BottomTabIds.branchIdAt(_routerShell.currentIndex) ??
      BottomTabIds.messages;
  double? get _sidebarWidth => _nav.sidebarWidth;
  double? _sidebarBeforeDrag;
  double? _sidebarDragWidth;

  void _cancelSidebarDrag() {
    if (_sidebarDragWidth == null) return;
    _sidebarDragWidth = null;
    _nav.setSidebarWidth(_sidebarBeforeDrag);
  }

  double get _videoSplitFraction => _nav.videoSplitFraction;

  StatefulNavigationShell get _routerShell =>
      (widget as MainTabView).navigationShell;

  static const _sidebarWidthKey = 'desktopSidebarWidth';
  static const _sidebarMax = AppMetric.desktopSidebarMax;
  static int _nextDesktopCallGeneration = 0;
  ActiveCall? _desktopCallIdentity;
  int _desktopCallGeneration = 0;
  int _desktopCallRevision = 0;
  int _desktopGroupEpoch = -1;
  bool _desktopGroupIsChannel = false;
  final Map<String, String> _desktopGroupNames = {};
  final Set<String> _desktopGroupNameLoads = {};
  bool _desktopGroupFallback = false;
  bool _desktopGroupMainRequested = false;
  bool _desktopPrivateFallback = false;

  @override
  void initState() {
    super.initState();
    if (_hasAiInbox) {
      _aiInbox.setMethodCallHandler((call) async {
        if (call.method == 'changed') await _openAiInbox();
      });
      _aiInboxLifecycle = AppLifecycleListener(onResume: _onAiUnlock);
    }
    AiNotificationInbox.instance.addListener(_onAiUnlock);
    AppLockController.shared.addListener(_onAiUnlock);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onAiUnlock());
    DesktopStatusTray.shared.openAssistant = _openAssistant;
    GroupCallManager.shared.start();
    CallSessionCoordinator.shared.confirmStop = () =>
        mounted ? confirmCallReplacement(context) : Future.value(false);
    AppShutdown.shared.attachCallManager(_calls);
    _calls.addListener(_syncDesktopCallWindow);
    GroupCallManager.shared.addListener(_syncDesktopCallWindow);
    TgcallsMediaEngine.remoteVideoSize.addListener(_syncDesktopCallWindow);
    TgcallsMediaEngine.localVideoSize.addListener(_syncDesktopCallWindow);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncDesktopCallWindow();
    });
    AppReviewPrompt.instance.start();
    unawaited(_loadSidebarWidth());
  }

  AppLifecycleListener? _aiInboxLifecycle;
  static const _aiInbox = MethodChannel('navo/ai_inbox');
  bool get _hasAiInbox =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  bool _checkingInbox = false;

  void _openAssistant() {
    final lock = AppLockController.shared;
    if (!mounted || lock.locked || lock.decoyMode) return;
    _selectTabId(BottomTabIds.aiClient);
  }

  void _onAiUnlock() {
    final lock = AppLockController.shared;
    if (!mounted || lock.locked || lock.decoyMode) return;
    if (AiNotificationInbox.instance.matches(TdClient.shared.activeSlot)) {
      if (_selection != BottomTabIds.aiClient) _openAssistant();
      return;
    }
    if (_hasAiInbox) unawaited(_openAiInbox());
  }

  // Query only whether something is waiting. The account pane asks before it
  // reads the selected items into an AI draft. No direct send action exists.
  Future<void> _openAiInbox() async {
    final lock = AppLockController.shared;
    if (_checkingInbox || !mounted || lock.locked || lock.decoyMode) return;
    _checkingInbox = true;
    final slot = TdClient.shared.activeSlot;
    try {
      final pending = await _aiInbox.invokeMethod<bool>('hasPending');
      if (pending == true &&
          mounted &&
          !lock.locked &&
          !lock.decoyMode &&
          slot == TdClient.shared.activeSlot &&
          _selection != BottomTabIds.aiClient) {
        _selectTabId(BottomTabIds.aiClient);
      }
    } on MissingPluginException {
      // No share extension on this build.
    } on PlatformException {
      // The queue remains available when the user next opens AI.
    } finally {
      _checkingInbox = false;
    }
  }

  void _syncDesktopCallWindow() {
    final windows = IndependentWindowCoordinator.instance;
    if (!mounted) return;
    if (!isDesktopPlatform || !windows.isDesktopBackend) {
      final mobileCall = _calls.call;
      windows.syncMobileCall(
        active: mobileCall != null,
        hasVideo: mobileCall?.isVideo == true,
      );
      return;
    }
    final call = _calls.call;
    final group = GroupCallManager.shared;
    if (call == null && group.active) {
      _syncDesktopGroupWindow(group, windows);
      return;
    }
    if (call == null) {
      _desktopCallIdentity = null;
      _desktopGroupEpoch = -1;
      _desktopPrivateFallback = false;
      _desktopCallRevision = 0;
      unawaited(windows.closeCall(throughGeneration: _desktopCallGeneration));
      return;
    }
    if (!identical(_desktopCallIdentity, call)) {
      _desktopCallIdentity = call;
      _desktopCallGeneration = ++_nextDesktopCallGeneration;
      _desktopCallRevision = 0;
    }
    final snapshot = CallWindowSnapshot(
      generation: _desktopCallGeneration,
      revision: ++_desktopCallRevision,
      callId: call.callId,
      peerUserId: call.peerUserId,
      peerName: call.peerName,
      phase: call.phase.name,
      isVideo: call.isVideo,
      isMuted: _calls.isMuted,
      isVideoEnabled: _calls.isVideoEnabled,
      isScreenSharing: _calls.isScreenSharing,
      isIncoming: !call.isOutgoing,
      remoteVideoWidth:
          TgcallsMediaEngine.remoteVideoSize.value?.width.round() ?? 0,
      remoteVideoHeight:
          TgcallsMediaEngine.remoteVideoSize.value?.height.round() ?? 0,
      localVideoWidth:
          TgcallsMediaEngine.localVideoSize.value?.width.round() ?? 0,
      localVideoHeight:
          TgcallsMediaEngine.localVideoSize.value?.height.round() ?? 0,
      peerPhotoFileId: call.peerPhoto?.id,
      peerPhotoMiniThumb: call.peerPhoto?.miniThumb,
      mediaError: _calls.mediaError,
      emojis: call.emojis,
      startedAtMilliseconds: call.startedAt?.millisecondsSinceEpoch,
      useFrontCamera: _calls.useFrontCamera,
    );
    unawaited(
      windows
          .syncCall(
            context,
            CallSurfaceSnapshot(
              accountSlot: TdClient.shared.activeSlot,
              snapshot: snapshot,
              onCommand: _handleDesktopCallCommand,
            ),
          )
          .then((opened) {
            if (!mounted || !identical(_calls.call, call)) return;
            if (_desktopPrivateFallback != !opened) {
              setState(() => _desktopPrivateFallback = !opened);
            }
          }),
    );
  }

  Future<void> _reopenDesktopPrivateCallWindow() async {
    if (!mounted || _calls.call == null) return;
    final opened = await IndependentWindowCoordinator.instance.reopenCall(
      context,
    );
    if (mounted && _calls.call != null) {
      setState(() => _desktopPrivateFallback = !opened);
    }
  }

  void _syncDesktopGroupWindow(
    GroupCallManager group,
    IndependentWindowCoordinator windows,
  ) {
    if (_desktopGroupEpoch != group.generation) {
      _desktopGroupEpoch = group.generation;
      _desktopCallIdentity = null;
      _desktopCallGeneration = ++_nextDesktopCallGeneration;
      _desktopCallRevision = 0;
      _desktopGroupNames.clear();
      _desktopGroupNameLoads.clear();
      _desktopGroupIsChannel = false;
      _desktopGroupFallback = false;
      _desktopGroupMainRequested = false;
      unawaited(_resolveDesktopGroupChatKind(group));
    }
    final participants = <Map<String, dynamic>>[];
    for (final participant in group.store.participants) {
      final sender = participant.obj('participant_id');
      if (sender == null) continue;
      final key = groupParticipantKey(sender);
      if (!_desktopGroupNames.containsKey(key) &&
          _desktopGroupNameLoads.length < 8 &&
          _desktopGroupNameLoads.add(key)) {
        unawaited(_resolveDesktopGroupName(group, sender, key));
      }
      participants.add({
        'key': key,
        'name': _desktopGroupNames[key] ?? '',
        'speaking': participant.boolean('is_speaking') == true,
        'raised': participant.boolean('is_hand_raised') == true,
        'self': participant.boolean('is_current_user') == true,
        'canMute': participant.boolean('can_be_muted_for_all_users') == true,
        'canUnmute':
            participant.boolean('can_be_unmuted_for_all_users') == true,
      });
    }
    final endpoints = <String>{
      if (group.store.isRtmp) 'unified',
      for (final video in group.visibleVideos)
        if (video.str('endpoint_id') != null) video.str('endpoint_id')!,
      if (group.videoEnabled) 'local',
      if (group.sharing) 'local_screen',
    };
    final videos = [
      for (final endpoint in endpoints)
        {
          'endpoint': endpoint,
          'width': (group.textures[endpoint]?['width'] as num?)?.toInt() ?? 0,
          'height': (group.textures[endpoint]?['height'] as num?)?.toInt() ?? 0,
          'screen':
              endpoint == 'local_screen' ||
              group.visibleVideos.any(
                (v) => v.str('endpoint_id') == endpoint && v['screen'] == true,
              ),
        },
    ];
    final epoch = group.generation;
    final snapshot = CallWindowSnapshot(
      generation: _desktopCallGeneration,
      revision: ++_desktopCallRevision,
      callId: group.groupCallId,
      peerUserId: group.chatId,
      peerName: group.title,
      phase: group.phase.name,
      isVideo: videos.isNotEmpty,
      isMuted: group.muted,
      isVideoEnabled: group.videoEnabled,
      isScreenSharing: group.sharing,
      isIncoming: false,
      group: {
        'session': epoch,
        'chatId': group.chatId,
        'channel': _desktopGroupIsChannel,
        'rtmp': group.store.isRtmp,
        'canManage': group.store.canManage,
        'canSpeak': group.store.canSpeak,
        'canBroadcastVideo': group.store.canBroadcastVideo,
        'handRaised': group.handRaised,
        'handBusy': group.handBusy,
        'controlsBusy': group.controlsBusy,
        'recording': (group.store.call.integer('record_duration') ?? 0) > 0,
        'muteNew': group.store.call.boolean('mute_new_participants') == true,
        'canMuteNew':
            group.store.call.boolean('can_toggle_mute_new_participants') ==
            true,
        'participants': participants,
        'loadedAllParticipants':
            group.store.call.boolean('loaded_all_participants') == true,
        'videos': videos,
        'pinned': group.pinned,
        'page': group.videoPage,
        'hasMore': group.hasMoreVideos,
        'error': group.error,
      },
    );
    unawaited(
      windows
          .syncCall(
            context,
            CallSurfaceSnapshot(
              accountSlot: group.slot,
              snapshot: snapshot,
              onCommand: (command) =>
                  _handleDesktopGroupCommand(command, epoch),
            ),
          )
          .then((opened) {
            if (!mounted || !group.current(epoch)) return;
            if (_desktopGroupMainRequested) return;
            if (_desktopGroupFallback != !opened) {
              setState(() => _desktopGroupFallback = !opened);
            }
            if (!opened && !group.expanded) {
              group.expanded = true;
              group.changed();
            }
          }),
    );
  }

  Future<void> _resolveDesktopGroupName(
    GroupCallManager group,
    Map<String, dynamic> sender,
    String key,
  ) async {
    final epoch = group.generation;
    try {
      final isUser = sender.type == 'messageSenderUser';
      final value = await group.request(
        isUser ? 'getUser' : 'getChat',
        isUser
            ? {'user_id': sender['user_id']}
            : {'chat_id': sender['chat_id']},
      );
      if (!mounted || !group.current(epoch)) return;
      _desktopGroupNames[key] = isUser
          ? TDParse.userName(value)
          : value.str('title') ?? '';
    } catch (_) {
      if (group.current(epoch)) _desktopGroupNames[key] = '';
    } finally {
      _desktopGroupNameLoads.remove(key);
      if (mounted && group.current(epoch)) _syncDesktopCallWindow();
    }
  }

  Future<void> _resolveDesktopGroupChatKind(GroupCallManager group) async {
    final epoch = group.generation;
    try {
      final chat = await group.request('getChat', {'chat_id': group.chatId});
      final type = chat.obj('type');
      if (type?.type != 'chatTypeSupergroup') return;
      final supergroup = await group.request('getSupergroup', {
        'supergroup_id': type?['supergroup_id'],
      });
      if (!mounted || !group.current(epoch)) return;
      _desktopGroupIsChannel = supergroup.boolean('is_channel') == true;
      _syncDesktopCallWindow();
    } catch (_) {}
  }

  Future<void> _reopenDesktopGroupWindow() async {
    final group = GroupCallManager.shared;
    if (!mounted || !group.active) return;
    final opened = await IndependentWindowCoordinator.instance.reopenCall(
      context,
    );
    if (mounted && group.active) {
      setState(() {
        _desktopGroupMainRequested = !opened;
        _desktopGroupFallback = !opened;
      });
      if (!opened && !group.expanded) {
        group.expanded = true;
        group.changed();
      }
    }
  }

  Future<Object?> _handleDesktopCallCommand(String command) async {
    final epoch = _calls.generation;
    switch (command) {
      case 'accept':
        await _calls.accept();
      case 'reject':
      case 'end':
        _calls.end();
      case 'toggleMute':
        await _calls.toggleMute();
      case 'setMuted:true':
        await _calls.setMuted(true);
      case 'setMuted:false':
        await _calls.setMuted(false);
      case 'toggleVideo':
        if (_calls.isVideoEnabled) {
          await _calls.disableVideo();
        } else {
          await _calls.enableVideo(_calls.useFrontCamera);
        }
      case 'setVideoEnabled:true':
        await _calls.setVideoEnabled(true);
      case 'setVideoEnabled:false':
        await _calls.setVideoEnabled(false);
      case 'enableVideo:front':
        await _calls.enableVideo(true);
      case 'enableVideo:rear':
        await _calls.enableVideo(false);
      case 'switchCamera':
        await _calls.switchCamera();
      case 'listCameraDevices':
        return _calls.listCameraDevices();
      case 'listScreenSources':
        final sources = await _calls.listScreenSources();
        return sources
            .map(
              (source) => {
                'id': source.id,
                'name': source.name,
                'isDisplay': source.isDisplay,
              },
            )
            .toList(growable: false);
      case 'stopScreenShare':
        await _calls.stopScreenShare();
      default:
        const cameraPrefix = 'selectCamera:';
        if (command.startsWith(cameraPrefix)) {
          await _calls.selectCamera(command.substring(cameraPrefix.length));
          return null;
        }
        const previewPrefix = 'getScreenSourcePreview:';
        if (command.startsWith(previewPrefix)) {
          final data =
              jsonDecode(command.substring(previewPrefix.length)) as Map;
          final bytes = await _calls.screenSourcePreview(
            data['sourceId'] as String,
            (data['width'] as num).toInt(),
          );
          return bytes == null ? null : base64Encode(bytes);
        }
        const prefix = 'startScreenShare:';
        if (command.startsWith(prefix)) {
          final id = command.substring(prefix.length);
          final sources = await _calls.listScreenSources();
          if (_calls.generation != epoch) return null;
          for (final source in sources) {
            if (source.id == id) {
              await _calls.startScreenShare(source);
              break;
            }
          }
        }
    }
    return null;
  }

  Future<Object?> _handleDesktopGroupCommand(String command, int epoch) async {
    final group = GroupCallManager.shared;
    if (!group.current(epoch) ||
        !group.active ||
        group.slot != TdClient.shared.activeSlot)
      return null;
    switch (command) {
      case 'setMuted:true':
        await group.setMuted(true);
      case 'setMuted:false':
        if (group.store.canUnmute) await group.setMuted(false);
      case 'toggleHand':
        if (!group.store.isRtmp) await group.toggleHandRaised();
      case 'setVideoEnabled:true':
        if (group.store.canBroadcastVideo) await group.setVideo(true);
      case 'setVideoEnabled:false':
        await group.setVideo(false);
      case 'listCameraDevices':
        return group.listCameraDevices();
      case 'listScreenSources':
        return group.listScreenSources();
      case 'stopScreenShare':
        await group.setSharing(null);
      case 'copyLink':
        return group.inviteLink();
      case 'loadMoreParticipants':
        if (group.store.call.boolean('loaded_all_participants') != true) {
          await group.action('loadGroupCallParticipants', {'limit': 100});
        }
      case 'openMain':
        if (mounted)
          setState(() {
            _desktopGroupMainRequested = true;
            _desktopGroupFallback = true;
          });
        group.expanded = true;
        group.changed();
      case 'leave':
        await group.leave();
      case 'endAll':
        if (group.store.canManage) {
          await group.action('endGroupCall');
          if (group.current(epoch)) await group.leave();
        }
      case 'muteNew':
        if (group.store.canManage &&
            group.store.call.boolean('can_toggle_mute_new_participants') ==
                true) {
          await group.action('toggleVideoChatMuteNewParticipants', {
            'mute_new_participants':
                group.store.call.boolean('mute_new_participants') != true,
          });
        }
      case 'stopRecording':
        if (group.store.canManage) await group.action('endGroupCallRecording');
      default:
        if (command.startsWith('selectCamera:')) {
          await group.selectCamera(command.substring('selectCamera:'.length));
        } else if (command.startsWith('startScreenShare:')) {
          if (group.store.canBroadcastVideo) {
            await group.setSharing(
              command.substring('startScreenShare:'.length),
            );
          }
        } else if (command.startsWith('getScreenSourcePreview:')) {
          final args =
              jsonDecode(command.substring('getScreenSourcePreview:'.length))
                  as Map<String, dynamic>;
          final bytes = await group.screenSourcePreview(
            args['sourceId'] as String,
            (args['width'] as num).toInt(),
          );
          return bytes is Uint8List ? base64Encode(bytes) : null;
        } else if (command.startsWith('pin:')) {
          final endpoint = command.substring(4);
          group.pinned = group.pinned == endpoint ? null : endpoint;
          group.videoPage = 0;
          await group.syncSubscriptions();
          group.changed();
        } else if (command.startsWith('page:')) {
          final page = int.tryParse(command.substring(5));
          if (page != null &&
              page >= 0 &&
              (page <= group.videoPage || group.hasMoreVideos)) {
            group.videoPage = page;
            await group.syncSubscriptions();
            group.changed();
          }
        } else if (command.startsWith('setTitle:')) {
          if (group.store.canManage)
            await group.action('setVideoChatTitle', {
              'title': command.substring('setTitle:'.length),
            });
        } else if (command.startsWith('startRecording:')) {
          if (group.store.canManage) {
            final mode = int.tryParse(
              command.substring('startRecording:'.length),
            );
            if (mode != null && mode >= 0 && mode <= 2) {
              await group.action('startGroupCallRecording', {
                'title': group.title,
                'record_video': mode > 0,
                'use_portrait_orientation': mode == 2,
              });
            }
          }
        } else if (command.startsWith('participant:')) {
          final parsed = GroupParticipantWindowCommand.tryParse(command);
          if (parsed != null) {
            final participant = group.store.participants
                .where(
                  (p) =>
                      groupParticipantKey(
                        p.obj('participant_id') ?? <String, dynamic>{},
                      ) ==
                      parsed.participantKey,
                )
                .firstOrNull;
            final allowed = parsed.operation == 'mute'
                ? participant?.boolean('can_be_muted_for_all_users') == true
                : participant?.boolean('can_be_unmuted_for_all_users') == true;
            if (participant != null && allowed && group.store.canManage) {
              await group.action('toggleGroupCallParticipantIsMuted', {
                'participant_id': participant['participant_id'],
                'is_muted': parsed.operation == 'mute',
              });
            }
          }
        }
    }
    return null;
  }

  Future<void> _loadSidebarWidth() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final w = prefs.getDouble(_sidebarWidthKey);
      if (!mounted || w == null) return;
      _nav.setSidebarWidth(
        w.clamp(AppMetric.desktopSidebarPreferredMin, _sidebarMax),
      );
    } catch (_) {}
  }

  Future<void> _persistSidebarWidth(double width) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_sidebarWidthKey, width);
    } catch (_) {}
  }

  @override
  void dispose() {
    AppShutdown.shared.detachCallManager(_calls);
    _calls.removeListener(_syncDesktopCallWindow);
    GroupCallManager.shared.removeListener(_syncDesktopCallWindow);
    TgcallsMediaEngine.remoteVideoSize.removeListener(_syncDesktopCallWindow);
    TgcallsMediaEngine.localVideoSize.removeListener(_syncDesktopCallWindow);
    VideoPlayerHost.instance.closeAll();
    if (_videoSplit.isOpen) {
      _videoSplit.close();
      unawaited(VideoPlayerOrientation.restoreAppDefault());
    }
    if (identical(dc.TabBarVisibility.instance, _tabBar)) {
      dc.TabBarVisibility.instance = null;
    }
    if (_hasAiInbox) {
      _aiInboxLifecycle?.dispose();
      AppLockController.shared.removeListener(_onAiUnlock);
      _aiInbox.setMethodCallHandler(null);
    }
    if (DesktopStatusTray.shared.openAssistant == _openAssistant) {
      DesktopStatusTray.shared.openAssistant = null;
    }
    _calls.dispose();
    _chatListController.dispose();
    _nav.dispose();
    super.dispose();
  }

  Widget _root(String id, {ValueChanged<Widget>? onOpenDetail}) {
    if (id == BottomTabIds.messages) {
      return ChatListView(controller: _chatListController);
    }
    final dest = BottomTabCatalog.resolve(id);
    if (dest == null) return const SizedBox.expand();
    // Phone tools: push-like chrome (back → messages). Split: plain tabs.
    final onBack = dest.hidesBottomBar && !usesSplitLayout(context)
        ? _backToMessages
        : null;
    return dest.rootBuilder(
      onOpenDetail: onOpenDetail,
      onBackToMessages: onBack,
    );
  }

  /// Tools shortcuts mirror drawer-push chrome: back returns to Messages.
  void _backToMessages() {
    try {
      context.read<dc.DrawerController>().close();
    } catch (_) {}
    const MessagesRouteData().go(context);
    AppReviewPrompt.instance.notifyChatListVisible();
  }

  Future<bool> _onWillPop() async {
    final drawer = context.read<dc.DrawerController>();
    if (drawer.isOpen) {
      drawer.close();
      return false;
    }
    if (context.canPop()) {
      context.pop();
      return false;
    }
    // Phone tools root: back returns to Messages. Split keeps tools as tabs.
    if (!usesSplitLayout(context) &&
        BottomTabCatalog.hidesBottomBar(_selection)) {
      _backToMessages();
      return false;
    }
    return true;
  }

  void _select(int i) {
    final theme = context.read<ThemeController>();
    final tabs = _visibleTabs(theme);
    if (i < 0 || i >= tabs.length) return;
    _selectTabId(tabs[i].id, theme: theme);
  }

  /// Bottom bars can emit a callback from an earlier animation frame. Resolve
  /// by persistent id rather than an index so a shortcut reordering or hidden
  /// archive entry can never select the wrong navigator.
  void _selectTabId(String tabId, {ThemeController? theme}) {
    final currentTheme = theme ?? context.read<ThemeController>();
    if (!_visibleTabs(currentTheme).any((tab) => tab.id == tabId) &&
        !_extras(currentTheme).any((tab) => tab.id == tabId)) {
      return;
    }
    final shouldToggleMessages = tabId == BottomTabIds.messages;
    if (tabId == _selection) {
      final shell = _routerShell;
      final branchIndex = BottomTabIds.branchIndexOf(tabId);
      if (branchIndex >= 0) {
        shell.goBranch(branchIndex, initialLocation: true);
        NavoRouter.activateVisibleBranch(tabId);
      }
      if (shouldToggleMessages) _toggleMessagesListTarget(currentTheme);
      return;
    }
    // Content itself swaps immediately. The short motion window only lets the
    // tab indicator animate without asking glass/wallpaper to repaint at full
    // quality behind it.
    final token = TransitionCoordinator.shared.begin(TransitionKind.tab);
    Future<void>.delayed(TransitionCoordinator.tabIndicatorDuration, () {
      TransitionCoordinator.shared.end(token);
    });
    final shell = _routerShell;
    final branchIndex = BottomTabIds.branchIndexOf(tabId);
    if (branchIndex >= 0) {
      shell.goBranch(branchIndex);
      NavoRouter.activateVisibleBranch(tabId);
    }
    if (shouldToggleMessages) _toggleMessagesListTarget(currentTheme);
  }

  void _toggleMessagesListTarget(ThemeController theme) {
    final unread = context.read<UnreadBadgeModel>();
    _chatListController.toggleFirstUnreadOrTop(
      mayHaveUnread: unread.countFor(theme.unreadBadgeMode) > 0,
    );
  }

  Future<void> _openMessagesChat(ChatListSelection chat) async {
    final generation = ++_chatOpenGeneration;
    // 简化交互：论坛群在分栏详情中直接进入“话题模式”线程（默认话题），
    // 频道私信群（管理员侧）保持普通聊天 + 选择会话入口。
    var selection = chat;
    if (chat.isForum &&
        chat.chat != null &&
        chat.initialMessageId == null &&
        chat.messageThreadId == null) {
      final isDm = await isAdministeredDirectMessagesGroup(chat.chatId);
      if (!mounted || generation != _chatOpenGeneration) return;
      if (!isDm) {
        final controller = ForumTopicController.shared;
        await controller.load(chat.chatId);
        if (!mounted || generation != _chatOpenGeneration) return;
        final topics = controller
            .topicsOf(chat.chatId)
            .where((t) => !t.isHidden)
            .toList();
        ForumTopicItem? defaultTopic;
        if (topics.isNotEmpty) {
          defaultTopic = topics.firstWhere(
            (t) => t.isGeneral,
            orElse: () => topics.firstWhere(
              (t) =>
                  t.unreadCount > 0 ||
                  controller.isLocallyUnread(chat.chatId, t.id),
              orElse: () => topics.first,
            ),
          );
        }
        selection = ChatListSelection(
          chatId: chat.chatId,
          title: defaultTopic?.name ?? chat.title,
          chat: chat.chat,
          seedMessage: chat.seedMessage,
          messageThreadId: defaultTopic?.id,
          keepProvidedTitle: chat.keepProvidedTitle,
          directMessagesTopic: chat.directMessagesTopic,
          forumTopicsMode: chat.forumTopicsMode,
          topicRailVertical: chat.topicRailVertical,
        );
      }
    }
    if (!mounted || generation != _chatOpenGeneration) return;
    NavoRouter.openChat(
      context,
      NavoChatTarget(
        chatId: selection.chatId,
        title: selection.title,
        messageId: selection.initialMessageId,
        threadId: selection.messageThreadId,
        chat: selection.chat,
        seedMessage: selection.seedMessage,
        keepProvidedTitle: selection.keepProvidedTitle,
        directMessagesTopic: selection.directMessagesTopic,
        forumTopicsMode: selection.forumTopicsMode,
        topicRailVertical: selection.topicRailVertical,
      ),
      fromChatList: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _nav,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final content = glass.GlassPage(
      enableBackgroundSampling: false,
      child: MultiProvider(
        providers: [
          // Routed phone lists and the desktop sidebar share the same command
          // owner. Do not subscribe the shell to imperative list commands.
          InheritedProvider<ChatListController>.value(
            value: _chatListController,
          ),
          ChangeNotifierProvider.value(value: _tabBar),
          ChangeNotifierProvider.value(value: _calls),
          ChangeNotifierProvider.value(value: _videoSplit),
        ],
        // Material ancestor so the tab content (bare Containers) gets a proper
        // DefaultTextStyle instead of the debug red/yellow-underline fallback.
        child: Material(
          type: MaterialType.transparency,
          child: _videoSplitHost(_rootStack),
        ),
      ),
    );
    final child = UpdateHost(
      blocked: () => _calls.call != null || _videoSplit.isOpen,
      child: BadgeNftNoticeHost(
        openTransfers: () => unawaited(openBadgeTransfers(context)),
        open: () => unawaited(
          NavoRouter.openSingletonPage(
            context,
            const BadgeCenterView(showReceived: true),
            singletonKey: 'drawer-badge-center',
          ),
        ),
        child: content,
      ),
    );

    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        const SingleActivator(LogicalKeyboardKey.escape): const EscapeIntent(),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            const OpenSearchIntent(),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            const OpenSearchIntent(),
        const SingleActivator(LogicalKeyboardKey.digit1, meta: true):
            const SwitchTabIntent(0),
        const SingleActivator(LogicalKeyboardKey.digit2, meta: true):
            const SwitchTabIntent(1),
        const SingleActivator(LogicalKeyboardKey.digit3, meta: true):
            const SwitchTabIntent(2),
        const SingleActivator(LogicalKeyboardKey.digit4, meta: true):
            const SwitchTabIntent(3),
        const SingleActivator(LogicalKeyboardKey.digit1, control: true):
            const SwitchTabIntent(0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true):
            const SwitchTabIntent(1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true):
            const SwitchTabIntent(2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true):
            const SwitchTabIntent(3),
        const SingleActivator(LogicalKeyboardKey.arrowUp):
            const NavigateChatListIntent(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown):
            const NavigateChatListIntent(1),
        const SingleActivator(LogicalKeyboardKey.enter):
            const ActivateChatListIntent(),
        const SingleActivator(LogicalKeyboardKey.numpadEnter):
            const ActivateChatListIntent(),
        const SingleActivator(LogicalKeyboardKey.equal, meta: true):
            const ZoomInterfaceIntent(0.1),
        const SingleActivator(LogicalKeyboardKey.equal, control: true):
            const ZoomInterfaceIntent(0.1),
        const SingleActivator(
          LogicalKeyboardKey.equal,
          meta: true,
          shift: true,
        ): const ZoomInterfaceIntent(
          0.1,
        ),
        const SingleActivator(
          LogicalKeyboardKey.equal,
          control: true,
          shift: true,
        ): const ZoomInterfaceIntent(
          0.1,
        ),
        const SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true):
            const ZoomInterfaceIntent(0.1),
        const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
            const ZoomInterfaceIntent(0.1),
        const SingleActivator(LogicalKeyboardKey.minus, meta: true):
            const ZoomInterfaceIntent(-0.1),
        const SingleActivator(LogicalKeyboardKey.minus, control: true):
            const ZoomInterfaceIntent(-0.1),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true):
            const ZoomInterfaceIntent(-0.1),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
            const ZoomInterfaceIntent(-0.1),
        const SingleActivator(LogicalKeyboardKey.digit0, meta: true):
            const ZoomInterfaceIntent(0, reset: true),
        const SingleActivator(LogicalKeyboardKey.digit0, control: true):
            const ZoomInterfaceIntent(0, reset: true),
        const SingleActivator(LogicalKeyboardKey.numpad0, meta: true):
            const ZoomInterfaceIntent(0, reset: true),
        const SingleActivator(LogicalKeyboardKey.numpad0, control: true):
            const ZoomInterfaceIntent(0, reset: true),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          EscapeIntent: TextInputGuardedAction<EscapeIntent>(
            onInvoke: (_) {
              unawaited(_onWillPop());
              return null;
            },
          ),
          OpenSearchIntent: TextInputGuardedAction<OpenSearchIntent>(
            onInvoke: (_) {
              final theme = context.read<ThemeController>();
              final tabs = _visibleTabs(theme);
              final messagesVisibleIndex = tabs.indexWhere(
                (t) => t.id == BottomTabIds.messages,
              );
              if (messagesVisibleIndex >= 0 &&
                  _selection != BottomTabIds.messages) {
                const MessagesRouteData().go(context);
              }
              _chatListController.openSearch();
              return null;
            },
          ),
          SwitchTabIntent: TextInputGuardedAction<SwitchTabIntent>(
            onInvoke: (intent) {
              _select(intent.visibleIndex);
              return null;
            },
          ),
          NavigateChatListIntent:
              TextInputGuardedAction<NavigateChatListIntent>(
                onInvoke: (intent) {
                  if (_selection != BottomTabIds.messages) return null;
                  _chatListController.navigateRelative(intent.delta);
                  return null;
                },
              ),
          ActivateChatListIntent:
              TextInputGuardedAction<ActivateChatListIntent>(
                onInvoke: (_) {
                  if (_selection != BottomTabIds.messages) return null;
                  _chatListController.activateSelection();
                  return null;
                },
              ),
          ZoomInterfaceIntent: CallbackAction<ZoomInterfaceIntent>(
            onInvoke: (intent) {
              final theme = context.read<ThemeController>();
              if (intent.reset) {
                theme.interfaceScale = 1.0;
              } else {
                theme.interfaceScale = theme.interfaceScale + intent.delta;
              }
              return null;
            },
          ),
        },
        child: child,
      ),
    );
  }

  Widget _rootStack(BuildContext rootContext) {
    return Stack(
      children: [
        _classicTabs(rootContext),
        _drawerOverlay(rootContext),
        if (showCallOverlay)
          GroupCallOverlay(
            desktopFallback: _desktopGroupFallback,
            onReopen: () => unawaited(_reopenDesktopGroupWindow()),
          ),
        // Full-screen call HUD over everything when a call is active.
        if (showCallOverlay && !isDesktopPlatform)
          ListenableBuilder(
            listenable: IndependentWindowCoordinator.instance,
            builder: (context, _) {
              final windows = IndependentWindowCoordinator.instance;
              return Consumer<CallManager>(
                builder: (context, calls, _) {
                  if (calls.call == null) return const SizedBox.shrink();
                  if (windows.mobileCallOverlayCompact) {
                    final safePadding = MediaQuery.paddingOf(context);
                    return Positioned(
                      right: safePadding.right + 12,
                      bottom: safePadding.bottom + 76,
                      width: 224,
                      height: 140,
                      child: CallScreen(manager: calls, compactOverlay: true),
                    );
                  }
                  return Positioned.fill(child: CallScreen(manager: calls));
                },
              );
            },
          ),
        if (showCallOverlay && isDesktopPlatform)
          ListenableBuilder(
            listenable: _calls,
            builder: (context, _) {
              final call = _calls.call;
              if (call == null) return const SizedBox.shrink();
              if (_desktopPrivateFallback) {
                return Positioned.fill(
                  child: Stack(
                    children: [
                      Positioned.fill(child: CallScreen(manager: _calls)),
                      Positioned(
                        right: 16,
                        bottom: 16,
                        child: NavoGlassButton(
                          onPressed: () =>
                              unawaited(_reopenDesktopPrivateCallWindow()),
                          child: Text(
                            AppStrings.t(AppStringKeys.videoPlayerRetry),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Positioned(
                top: MediaQuery.paddingOf(context).top + 12,
                right: MediaQuery.paddingOf(context).right + 14,
                child: Material(
                  elevation: 8,
                  color: const Color(0xE61B222B),
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: () => unawaited(
                          IndependentWindowCoordinator.instance.reopenCall(
                            context,
                          ),
                        ),
                        icon: Icon(
                          HeroAppIcons.phone.data,
                          color: AppColors.dark.success,
                        ),
                        label: Text(
                          call.peerName,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      NavoGlassIconButton(
                        tooltip: AppStrings.t(
                          _calls.isMuted
                              ? AppStringKeys.callUnmute
                              : AppStringKeys.callMute,
                        ),
                        onPressed: _calls.toggleMute,
                        icon: Icon(
                          _calls.isMuted ? Icons.mic_off : Icons.mic,
                          color: Colors.white,
                        ),
                      ),
                      NavoGlassIconButton(
                        tooltip: AppStrings.t(AppStringKeys.callHangUp),
                        onPressed: _calls.end,
                        tint: AppTheme.dangerFill,
                        icon: Icon(
                          HeroAppIcons.phoneSlash.data,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _sizedRoot(WidgetBuilder rootBuilder) => LayoutBuilder(
    builder: (context, constraints) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        size: Size(constraints.maxWidth, constraints.maxHeight),
        displayFeatures: const [],
      ),
      child: Builder(builder: rootBuilder),
    ),
  );

  Widget _videoSplitHost(WidgetBuilder rootBuilder) {
    if (isDesktopPlatform) return Builder(builder: rootBuilder);
    return AnimatedBuilder(
      animation: _videoSplit,
      builder: (context, _) {
        final session = _videoSplit.session;
        if (session == null) return Builder(builder: rootBuilder);
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >= 760 &&
                constraints.maxWidth > constraints.maxHeight;
            if (wide) {
              final videoWidth = _clampSplitExtent(
                totalExtent: constraints.maxWidth,
                fraction: _videoSplitFraction,
                preferredMin: 280,
                reservedExtent: 320,
                fallbackMin: 180,
              );
              return Row(
                children: [
                  Expanded(child: _sizedRoot(rootBuilder)),
                  _videoSplitDivider(
                    vertical: true,
                    onDrag: (delta) => _nav.setVideoSplitFraction(
                      _videoSplitFraction - delta / constraints.maxWidth,
                    ),
                  ),
                  SizedBox(width: videoWidth, child: _videoSibling(session)),
                ],
              );
            }

            final videoHeight = _clampSplitExtent(
              totalExtent: constraints.maxHeight,
              fraction: _videoSplitFraction,
              preferredMin: 220,
              reservedExtent: 260,
              fallbackMin: 96,
            );
            final topInset = MediaQuery.paddingOf(context).top;
            return Column(
              children: [
                SizedBox(
                  height: videoHeight + topInset,
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.78),
                    child: Column(
                      children: [
                        SizedBox(height: topInset),
                        Expanded(child: _videoSibling(session)),
                      ],
                    ),
                  ),
                ),
                _videoSplitDivider(
                  vertical: false,
                  onDrag: (delta) => _nav.setVideoSplitFraction(
                    _videoSplitFraction + delta / constraints.maxHeight,
                  ),
                ),
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: _sizedRoot(rootBuilder),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  double _clampSplitExtent({
    required double totalExtent,
    required double fraction,
    required double preferredMin,
    required double reservedExtent,
    required double fallbackMin,
  }) {
    if (!totalExtent.isFinite || totalExtent <= 0) return fallbackMin;
    final upper = math.max(fallbackMin, totalExtent - reservedExtent);
    final lower = math.min(preferredMin, upper);
    return (totalExtent * fraction).clamp(lower, upper).toDouble();
  }

  Widget _videoSibling(VideoSplitSession session) {
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.78),
      child: VideoPlayerView(
        key: ValueKey(session.video.id),
        video: session.video,
        thumb: session.thumb,
        width: session.width,
        height: session.height,
        presentation: VideoPlayerPresentation.embedded,
        onClose: _closeSplit,
        sourceChatId: session.chatId,
        messageId: session.messageId,
        messageContext: session.messageContext,
        currentMode: VideoDisplayMode.split,
        onSwitchMode: (mode) => _switchSiblingVideoMode(session, mode),
      ),
    );
  }

  Widget _videoSplitDivider({
    required bool vertical,
    required ValueChanged<double> onDrag,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (details) =>
          onDrag(vertical ? details.delta.dx : details.delta.dy),
      child: Container(
        width: vertical ? 14 : double.infinity,
        height: vertical ? double.infinity : 14,
        color: context.colors.divider,
        alignment: Alignment.center,
        child: Container(
          width: vertical ? 3 : 52,
          height: vertical ? 52 : 3,
          decoration: BoxDecoration(
            color: context.colors.textTertiary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }

  void _switchSiblingVideoMode(
    VideoSplitSession session,
    VideoDisplayMode mode,
  ) {
    switch (mode) {
      case VideoDisplayMode.split:
        break;
      case VideoDisplayMode.pictureInPicture:
        // 先标记交接再关闭分屏：旧分屏播放器在 dispose 前暂停并保留已
        // 下载数据，避免悬浮窗与分屏同时发声/重复下载。
        _videoSplit.beginHandoff();
        _closeSplit();
        VideoPlayerHost.instance.showPictureInPicture(session);
        break;
      case VideoDisplayMode.fullscreen:
        // 之前这里只开全屏不关分屏，导致分屏继续播放（双画面/双声音）。
        _videoSplit.beginHandoff();
        unawaited(VideoPlayerHost.instance.showFullscreen(session));
        _closeSplit();
        break;
    }
  }

  void _closeSplit() {
    _videoSplit.close();
    // 分屏允许横竖屏自由旋转，关闭后恢复应用默认朝向（手机=竖屏）。
    unawaited(VideoPlayerOrientation.restoreAppDefault());
  }

  void _openShortcutsEditor() {
    unawaited(
      NavoRouter.openSingletonPage(
        context,
        const BottomShortcutsEditor(),
        singletonKey: 'bottom-shortcuts-editor',
      ),
    );
  }

  List<_MainTabItem> get _branchTabs => [
    _messagesTab,
    for (final id in BottomTabIds.branchOrder.skip(1))
      if (BottomTabCatalog.resolve(id) case final destination?)
        _MainTabItem(id, destination.labelKey, destination.icon),
  ];

  // MARK: - Adaptive liquid-glass navigation

  Widget _classicTabs(BuildContext layoutContext) {
    final theme = context.watch<ThemeController>();
    final tabs = _visibleTabs(theme);
    final extras = _extras(theme);
    final routerShell = _routerShell;
    final routedTab =
        BottomTabIds.branchIdAt(routerShell.currentIndex) ??
        BottomTabIds.messages;
    if (![...tabs, ...extras].any((tab) => tab.id == routedTab)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _selection != routedTab) return;
        const MessagesRouteData().go(context);
      });
    }
    if (!usesSplitLayout(layoutContext)) {
      final phone = _PhoneRootTabShell(
        tabId: routedTab,
        isBranchRoot: NavoRouter.isBranchRoot(
          routedTab,
          (widget as MainTabView).routeState.uri,
        ),
        onSelectId: _selectTabId,
        onEditShortcuts: _openShortcutsEditor,
        onClearUnread: _chatListController.markAllRead,
        root: routerShell,
      );
      final geometry = AppChromeLayout.fromMediaQuery(
        MediaQuery.of(layoutContext),
      );
      if (geometry.verticalHinge != null || geometry.horizontalHinge != null) {
        // Keep all foreground controls on one unobstructed sub-screen when
        // neither side can host a readable list/detail pair.
        return DisplayFeatureSubScreen(
          anchorPoint: geometry.rightPaneWidth > geometry.leftPaneWidth
              ? Offset(geometry.width, 0)
              : Offset.zero,
          child: AppChromeLayoutScope(
            split: false,
            child: AppSafeContentViewport(child: phone),
          ),
        );
      }
      return AppChromeLayoutScope(
        split: false,
        child: AppSafeContentViewport(child: phone),
      );
    }
    if (usesSplitLayout(layoutContext)) {
      return AppChromeLayoutScope(
        split: true,
        inspector: AppChromeLayout.fromMediaQuery(
          MediaQuery.of(layoutContext),
        ).supportsInspector,
        child: _tabletSplitTabs(layoutContext, routedTab),
      );
    }
    return routerShell;
  }

  // The pane already includes the window safe insets. Adding SafeArea here
  // would lift the dock by the bottom inset a second time.
  Widget _sidebarDock(String active) => Consumer<UnreadBadgeModel>(
    builder: (context, model, _) => NavoSidebarDock(
      active: active,
      unread: model.countFor(context.watch<ThemeController>().unreadBadgeMode),
      onEdit: _openShortcutsEditor,
      onSelect: _selectTabId,
      onClearUnread: _chatListController.markAllRead,
    ),
  );

  Widget _tabletSplitTabs(BuildContext layoutContext, String activeTabId) {
    final theme = context.watch<ThemeController>();
    final media = MediaQuery.of(layoutContext);
    final size = media.size;
    final layout = AppChromeLayout.fromMediaQuery(media);
    final hinge = layout.verticalHinge;
    const inset = AppMetric.floatingSidebarInset;
    const gap = AppMetric.floatingSidebarGap;
    final leftInset = media.padding.left + inset;
    final rightInset = media.padding.right + inset;
    final topInset =
        math.max(
          media.padding.top,
          isMacDesktop ? AppMetric.desktopTitleBarHeight : 0,
        ) +
        inset;
    final bottomInset = media.padding.bottom + inset;
    final available = layout.safeWidth;
    final dock = _visibleTabs(theme).length > 1 || _extras(theme).isNotEmpty;
    final sidebarWidth = hinge == null
        ? layout.sidebarWidth(
            _sidebarWidth ??
                (layout.supportsInspector
                    ? math.min(
                        available * AppMetric.desktopSidebarFraction,
                        layout.inspectorSidebarBudget,
                      )
                    : available * AppMetric.desktopSidebarFraction),
            min: _sidebarMinFor(theme, layoutContext),
          )
        : math.max(0.0, hinge.left - leftInset);
    final paneHeight = math.max(0.0, size.height - topInset - bottomInset);
    const detailRadius = BorderRadius.all(Radius.circular(AppRadius.sheet));
    final detailWidth = hinge == null
        ? math.max(
            0.0,
            size.width -
                leftInset -
                sidebarWidth -
                AppMetric.floatingSidebarHandleWidth -
                gap -
                rightInset,
          )
        : math.max(0.0, size.width - hinge.right - rightInset);
    return ChatWallpaperLayer(
      child: Row(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(leftInset, topInset, 0, bottomInset),
            child: SizedBox(
              width: sidebarWidth,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  glassCard(
                    padding: EdgeInsets.zero,
                    clipBehavior: Clip.hardEdge,
                    borderRadius: BorderRadius.circular(AppRadius.sheet),
                    child: MediaQuery(
                      data: media.copyWith(
                        size: Size(sidebarWidth, paneHeight),
                        displayFeatures: const [],
                        padding: media.padding.copyWith(
                          top: 0,
                          left: 0,
                          right: 0,
                          bottom: dock ? AppChromeLayout.dockHeight + 20 : 0,
                        ),
                        viewPadding: EdgeInsets.only(
                          bottom: dock ? AppChromeLayout.dockHeight + 20 : 0,
                        ),
                      ),
                      child: _LazyTabStack(
                        selection: BottomTabIds.branchIndexOf(activeTabId),
                        items: _branchTabs,
                        builder: (tab) => tab.id == BottomTabIds.messages
                            ? _tabletSidebarRoot(tab.id)
                            : SafeArea(
                                top: false,
                                left: false,
                                right: false,
                                child: _tabletSidebarRoot(tab.id),
                              ),
                      ),
                    ),
                  ),
                  if (dock)
                    Positioned(
                      left: 4,
                      right: 4,
                      bottom: 4,
                      child: _sidebarDock(activeTabId),
                    ),
                ],
              ),
            ),
          ),
          if (hinge == null) ...[
            _sidebarResizeHandle(available, layoutContext, sidebarWidth),
            const SizedBox(width: gap),
          ] else
            SizedBox(width: hinge.width),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                0,
                topInset,
                rightInset,
                bottomInset,
              ),
              child: ClipRRect(
                borderRadius: detailRadius,
                clipBehavior: Clip.antiAlias,
                child: MediaQuery(
                  data: media.copyWith(
                    size: Size(detailWidth, paneHeight),
                    displayFeatures: const [],
                    padding: EdgeInsets.zero,
                    viewPadding: EdgeInsets.zero,
                  ),
                  // 右侧详情列各 tab 用 IndexedStack 常驻：切换 tab 不销毁
                  // 重建玻璃 chrome，避免“切换界面时右侧栏模糊一闪”的卡顿感。
                  // 根层壁纸已铺满右侧区域：内嵌页面跳过自己的壁纸。
                  child: EmbeddedWallpaperScope(
                    showWallpaper: false,
                    managesConversationWallpaper:
                        EmbeddedWallpaperScope.maybeOf(
                          layoutContext,
                        )?.managesConversationWallpaper ??
                        false,
                    child: ScrollEdgeClipScope(
                      borderRadius: detailRadius,
                      child: _routerShell,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 侧栏可拖动的上限：保留右侧详情列的最小宽度（全局 desktopDetailMinWidth），
  /// 防止把右侧拉成移动端式窄列/塌陷。
  double _sidebarMinFor(ThemeController theme, BuildContext layoutContext) {
    final layout = AppChromeLayout.fromMediaQuery(MediaQuery.of(layoutContext));
    final side = theme.chatFolderTabsPlacement == ChatFolderTabsPlacement.side;
    final preferred = side
        ? AppMetric.desktopSidebarMin
        : AppMetric.desktopSidebarPreferredMin;
    // A saved narrow width must not silently change folder placement. Keep
    // the detail pane readable when a small split cannot fit the preferred size.
    return layout.sidebarWidth(preferred);
  }

  double _sidebarUpperBound(double windowWidth, {required double min}) {
    const chrome =
        AppMetric.floatingSidebarHandleWidth +
        AppMetric.floatingSidebarGap +
        AppMetric.floatingSidebarInset * 2;
    final byDetail = windowWidth - 480 - chrome;
    return math.max(
      min,
      math.min(_sidebarMax, math.min(windowWidth * 0.55, byDetail)),
    );
  }

  Widget _sidebarResizeHandle(
    double windowWidth,
    BuildContext layoutContext,
    double renderedWidth,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Fill the hit area so the native window doesn't show through as a
    // black strip; keep only a soft hairline for the pane edge.
    final hairline = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final min = _sidebarMinFor(context.read<ThemeController>(), layoutContext);
    return Listener(
      onPointerCancel: (_) => _cancelSidebarDrag(),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            _sidebarBeforeDrag = _sidebarWidth;
            _sidebarDragWidth = renderedWidth;
          },
          onHorizontalDragCancel: _cancelSidebarDrag,
          onHorizontalDragUpdate: (details) {
            final current = _sidebarDragWidth ?? renderedWidth;
            final next =
                (current +
                        details.delta.dx *
                            (Directionality.of(context) == TextDirection.rtl
                                ? -1
                                : 1))
                    .clamp(min, _sidebarUpperBound(windowWidth, min: min))
                    .toDouble();
            _sidebarDragWidth = next;
            _nav.setSidebarWidth(next);
          },
          onHorizontalDragEnd: (_) {
            final w = _sidebarDragWidth;
            _sidebarDragWidth = null;
            if (w != null) unawaited(_persistSidebarWidth(w));
          },
          child: SizedBox(
            width: AppMetric.floatingSidebarHandleWidth,
            child: Center(
              child: Container(
                width: AppMetric.floatingSidebarHairlineWidth,
                height: AppMetric.floatingSidebarHairlineHeight,
                decoration: BoxDecoration(
                  color: hairline,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabletSidebarRoot(String tabId) {
    if (tabId == BottomTabIds.messages || tabId == BottomTabIds.aiClient) {
      final visible = NavoRouter.visibleNavigation;
      if (visible == null) return const SizedBox.expand();
      return ValueListenableBuilder<VisibleNavigationSnapshot>(
        valueListenable: visible,
        builder: (context, navigation, _) => ChatListView(
          controller: _chatListController,
          selectedChatId: navigation.branch == BottomTabIds.messages
              ? navigation.chatId
              : null,
          onChatSelected: (chat) => unawaited(_openMessagesChat(chat)),
          onOpenDetail: (page) => unawaited(NavoRouter.pushPage(context, page)),
        ),
      );
    }
    if (tabId == BottomTabIds.saved) {
      return const SavedMessagesTabRoot(sidebarOnly: true);
    }
    return _root(
      tabId,
      onOpenDetail: (detail) {
        unawaited(NavoRouter.pushPage(context, detail));
      },
    );
  }

  // MARK: - Adaptive account panel

  Widget _drawerOverlay(BuildContext layoutContext) {
    final layout = AppChromeLayout.fromMediaQuery(MediaQuery.of(layoutContext));
    final overlay = Consumer<dc.DrawerController>(
      builder: (context, drawer, _) {
        final media = MediaQuery.of(context);
        final wide = usesSplitLayout(context);
        final usableWidth = math.max(
          0.0,
          media.size.width - media.padding.horizontal,
        );
        final panelWidth = wide
            ? math.min(usableWidth * 0.34, 420.0)
            : math.max(0.0, usableWidth - AppSpacing.md * 2);
        final panelHeight = math.max(
          0.0,
          math.min(
            media.size.height - media.padding.vertical - AppSpacing.md * 2,
            680.0,
          ),
        );
        final showProfileContent = drawer.isOpen || drawer.isAnimating;
        return IgnorePointer(
          ignoring: !drawer.isOpen,
          child: Stack(
            children: [
              AnimatedOpacity(
                duration: MotionLevel.of(context).time(115, 205, 255),
                curve: Curves.easeOutCubic,
                opacity: drawer.isOpen ? 1 : 0,
                child: GestureDetector(
                  onTap: drawer.close,
                  child: Container(color: context.colors.overlayScrim),
                ),
              ),
              Positioned(
                left: wide
                    ? media.padding.left
                    : media.padding.left + AppSpacing.md,
                right: wide ? null : media.padding.right + AppSpacing.md,
                top: wide ? media.padding.top : null,
                bottom: wide
                    ? media.padding.bottom
                    : media.padding.bottom + AppSpacing.md,
                width: wide ? panelWidth : null,
                height: wide ? null : panelHeight,
                // Do not wrap FrostedSurface/BackdropFilter in Opacity —
                // Impeller rejects inherited opacity on those contents and
                // floods the log (and burns frames) on Android.
                child: AnimatedSlide(
                  // The hidden positions differ by layout (left vs bottom).
                  // Recreate the tween when the window crosses that boundary
                  // so a closed drawer never slides diagonally over content.
                  key: ValueKey(wide),
                  duration: MotionLevel.of(context).time(115, 205, 255),
                  curve: Curves.easeOutCubic,
                  offset: drawer.isOpen
                      ? Offset.zero
                      : (wide ? const Offset(-1.08, 0) : const Offset(0, 1.08)),
                  child: _DrawerDismissGesture(
                    wide: wide,
                    onDismiss: drawer.close,
                    child: Material(
                      color: Colors.transparent,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          wide ? AppMetric.floatingSidebarInset : 0,
                          wide ? AppMetric.floatingSidebarInset : 0,
                          0,
                          wide ? AppMetric.floatingSidebarInset : 0,
                        ),
                        child: glassControlGroup(
                          // The profile contains its own glass controls, so
                          // use a shared layer instead of nesting them inside
                          // a foundational GlassContainer.
                          enableBlur: drawer.isOpen,
                          blur: GlassBlur.regular,
                          material: GlassMaterial.elevated,
                          semantic: GlassSemantic.overlay,
                          showShadow: true,
                          showHighlight: true,
                          clipBehavior: Clip.hardEdge,
                          borderRadius: BorderRadius.circular(
                            wide ? AppRadius.sheet : AppRadius.floatingChrome,
                          ),
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: ColoredBox(
                                  // The account page is a reading surface inside the glass shell.
                                  color: opaqueSurfaceColor(context),
                                ),
                              ),
                              Positioned.fill(
                                // Keep the account page mounted while closed.
                                // The previous motion shell intentionally hid
                                // ProfileView until the slide completed, which
                                // exposed a blank panel for one or more frames.
                                child: Offstage(
                                  offstage: !showProfileContent,
                                  child: TickerMode(
                                    enabled: showProfileContent,
                                    child: RepaintBoundary(
                                      child: ProfileView(
                                        onOpenPage: (page, {pageKey}) {
                                          context
                                              .read<dc.DrawerController>()
                                              .close();
                                          unawaited(
                                            pageKey == null
                                                ? NavoRouter.pushPage<void>(
                                                    context,
                                                    page,
                                                  )
                                                : NavoRouter.openSingletonPage(
                                                    context,
                                                    page,
                                                    singletonKey: pageKey,
                                                  ),
                                          );
                                        },
                                        onOpenUser: (userId, name) {
                                          context
                                              .read<dc.DrawerController>()
                                              .close();
                                          unawaited(
                                            NavoRouter.openUserProfile(
                                              context,
                                              userId: userId,
                                              name: name,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (!wide)
                                Positioned(
                                  top: 8,
                                  left: 0,
                                  right: 0,
                                  child: _MobileDrawerDismissHandle(
                                    onDismiss: drawer.close,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!layout.split &&
        (layout.verticalHinge != null || layout.horizontalHinge != null)) {
      return DisplayFeatureSubScreen(
        anchorPoint: layout.rightPaneWidth > layout.leftPaneWidth
            ? Offset(layout.width, 0)
            : Offset.zero,
        child: AppChromeLayoutScope(split: false, child: overlay),
      );
    }
    return overlay;
  }
}

/// Lets the account panel be dismissed with the platform-natural outward
/// gesture without adding a competing recognizer for its scrollable content.
class _DrawerDismissGesture extends StatelessWidget {
  const _DrawerDismissGesture({
    required this.wide,
    required this.onDismiss,
    required this.child,
  });

  final bool wide;
  final VoidCallback onDismiss;
  final Widget child;

  static const _dismissDistance = 72.0;
  static const _dismissVelocity = 700.0;

  bool _shouldDismiss(double distance, double velocity) =>
      distance >= _dismissDistance || velocity >= _dismissVelocity;

  @override
  Widget build(BuildContext context) {
    if (wide) {
      return Stack(
        children: [
          child,
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 24,
            child: _DesktopDrawerDismissEdge(
              shouldDismiss: _shouldDismiss,
              onDismiss: onDismiss,
            ),
          ),
        ],
      );
    }
    // Mobile dismissal is intentionally limited to the top handle. Wrapping
    // the entire ProfileView makes this recognizer compete with its ListView
    // and produces visible scroll jitter.
    return child;
  }
}

class _DesktopDrawerDismissEdge extends StatelessWidget {
  const _DesktopDrawerDismissEdge({
    required this.shouldDismiss,
    required this.onDismiss,
  });

  final bool Function(double distance, double velocity) shouldDismiss;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    var dragDistance = 0.0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (details) => dragDistance -= details.delta.dx,
      onHorizontalDragEnd: (details) {
        final velocity = details.velocity.pixelsPerSecond.dx;
        if (shouldDismiss(dragDistance, -velocity)) onDismiss();
      },
    );
  }
}

class _MobileDrawerDismissHandle extends StatelessWidget {
  const _MobileDrawerDismissHandle({required this.onDismiss});

  final VoidCallback onDismiss;

  static const _dismissDistance = 72.0;
  static const _dismissVelocity = 700.0;

  @override
  Widget build(BuildContext context) {
    var dragDistance = 0.0;
    return Semantics(
      button: true,
      label: 'Close account menu',
      onTap: onDismiss,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onDismiss,
        onVerticalDragUpdate: (details) => dragDistance += details.delta.dy,
        onVerticalDragEnd: (details) {
          final velocity = details.velocity.pixelsPerSecond.dy;
          if (dragDistance >= _dismissDistance ||
              velocity >= _dismissVelocity) {
            onDismiss();
          }
        },
        child: SizedBox(
          height: 32,
          child: Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: context.colors.textTertiary.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Defers a heavy split-detail subtree until the current transition has
/// settled. This keeps the outgoing detail responsive and also cancels itself
/// naturally when the keyed detail is replaced before it mounts.
class _DeferredDetailMount extends StatefulWidget {
  const _DeferredDetailMount({required this.builder});

  final WidgetBuilder builder;

  @override
  State<_DeferredDetailMount> createState() => _DeferredDetailMountState();
}

class _DeferredDetailMountState extends State<_DeferredDetailMount> {
  bool _mountedChild = false;

  @override
  void initState() {
    super.initState();
    TransitionCoordinator.shared.addListener(_tryMount);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryMount());
  }

  @override
  void dispose() {
    TransitionCoordinator.shared.removeListener(_tryMount);
    super.dispose();
  }

  void _tryMount() {
    if (!mounted ||
        _mountedChild ||
        TransitionCoordinator.shared.profile.isAnimating) {
      return;
    }
    setState(() => _mountedChild = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_mountedChild) return widget.builder(context);
    return ColoredBox(color: context.colors.chatBackground);
  }
}

/// 分栏里打开论坛/话题类聊天：若是频道私信群则进普通聊天窗口（头部提供
/// “选择会话”），否则走既有的话题浏览分栏。
class _ForumDmSplitDetail extends StatefulWidget {
  const _ForumDmSplitDetail({
    required this.chat,
    required this.title,
    required this.headerHeight,
    required this.headerColor,
  });

  final ChatSummary chat;
  final String title;
  final double headerHeight;
  final Color headerColor;

  @override
  State<_ForumDmSplitDetail> createState() => _ForumDmSplitDetailState();
}

class _ForumDmSplitDetailState extends State<_ForumDmSplitDetail> {
  bool? _isDm;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final isDm = await isAdministeredDirectMessagesGroup(widget.chat.id);
    if (!mounted) return;
    setState(() => _isDm = isDm);
  }

  @override
  Widget build(BuildContext context) {
    if (_isDm == true) {
      return ChatView(
        chatId: widget.chat.id,
        title: widget.title,
        seedMessage: widget.chat.lastChatMessage,
        initialChat: widget.chat,
        headerHeight: widget.headerHeight,
        headerColor: widget.headerColor,
        showHeaderDivider: false,
      );
    }
    if (_isDm == false) {
      return _ForumSplitDetailPane(
        chat: widget.chat,
        headerHeight: widget.headerHeight,
        headerColor: widget.headerColor,
      );
    }
    return const Center(
      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
    );
  }
}

class _ForumSplitDetailPane extends StatefulWidget {
  const _ForumSplitDetailPane({
    required this.chat,
    required this.headerHeight,
    required this.headerColor,
  });

  final ChatSummary chat;
  final double headerHeight;
  final Color headerColor;

  @override
  State<_ForumSplitDetailPane> createState() => _ForumSplitDetailPaneState();
}

class _ForumSplitDetailPaneState extends State<_ForumSplitDetailPane> {
  var _index = 0;
  int? _topicThreadId;

  Future<void> _showChatMode() async {
    await TopicGroupDisplayPreference.set(TopicGroupDisplayMode.chat);
    if (!mounted) return;
    setState(() => _index = 0);
  }

  Future<void> _showChannelMode([int? threadId]) async {
    await TopicGroupDisplayPreference.set(TopicGroupDisplayMode.channel);
    if (!mounted) return;
    setState(() {
      _index = 1;
      _topicThreadId = threadId;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return _index == 0
        ? ChatView(
            chatId: widget.chat.id,
            title: widget.chat.title,
            seedMessage: widget.chat.lastChatMessage,
            initialChat: widget.chat,
            showBackButton: false,
            headerHeight: widget.headerHeight,
            headerColor: widget.headerColor,
            showHeaderDivider: false,
            headerBottom: _tabSwitcher(c),
            onOpenTopicMode: (threadId) =>
                unawaited(_showChannelMode(threadId)),
          )
        : TopicChatView(
            key: ValueKey('${widget.chat.id}:${_topicThreadId ?? 0}'),
            chat: widget.chat,
            initialThreadId: _topicThreadId,
            showBackButton: false,
            headerHeight: widget.headerHeight,
            headerColor: widget.headerColor,
            onOpenChatView: () => unawaited(_showChatMode()),
          );
  }

  Widget _tabSwitcher(AppColors c) {
    return Container(
      color: Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          height: 32,
          decoration: BoxDecoration(
            color: c.searchFill,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ForumDetailTabButton(
                selected: _index == 0,
                icon: HeroAppIcons.solidMessage,
                label: AppStringKeys.tabMessages,
                onTap: () => unawaited(_showChatMode()),
              ),
              _ForumDetailTabButton(
                selected: _index == 1,
                icon: HeroAppIcons.hashtag,
                label: AppStringKeys.topicChatAllTopics,
                onTap: () => unawaited(_showChannelMode()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForumDetailTabButton extends StatelessWidget {
  const _ForumDetailTabButton({
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final AppIconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 180),
        ),
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? context.colors.action : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Row(
          children: [
            AppIcon(
              icon,
              size: 17,
              color: selected ? context.colors.onAction : c.textSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              label.l10n(context),
              style: AppTextStyle.footnote(
                selected ? context.colors.onAction : c.textSecondary,
                weight: AppTextWeight.semibold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MainTabItem {
  const _MainTabItem(this.id, this.label, this.icon);

  final String id;
  final String label;
  final AppIconData icon;

  bool get isMessages => id == BottomTabIds.messages;
}

class _LazyTabStack extends StatefulWidget {
  const _LazyTabStack({
    required this.selection,
    required this.items,
    required this.builder,
  });

  final int selection;
  final List<_MainTabItem> items;
  final Widget Function(_MainTabItem tab) builder;

  @override
  State<_LazyTabStack> createState() => _LazyTabStackState();
}

class _LazyTabStackState extends State<_LazyTabStack> {
  final List<String> _recentTabIds = [];

  @override
  void initState() {
    super.initState();
    _rememberSelection();
  }

  @override
  void didUpdateWidget(covariant _LazyTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    _recentTabIds.removeWhere((id) => !widget.items.any((tab) => tab.id == id));
    _rememberSelection();
  }

  void _rememberSelection() {
    if (widget.items.isEmpty) return;
    final selectedIndex = widget.selection
        .clamp(0, widget.items.length - 1)
        .toInt();
    final id = widget.items[selectedIndex].id;
    _recentTabIds.remove(id);
    _recentTabIds.add(id);
    final limit = MemoryBudgetController.maxRetainedTabs;
    while (_recentTabIds.length > limit) {
      _recentTabIds.removeAt(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.expand();
    final selectedIndex = widget.selection
        .clamp(0, widget.items.length - 1)
        .toInt();
    return BranchMotion(
      active: widget.items[selectedIndex].id,
      child: IndexedStack(
        index: selectedIndex,
        children: [
          for (var index = 0; index < widget.items.length; index++)
            if (widget.items[index] case final tab)
              _recentTabIds.contains(tab.id)
                  // Stable per-tab identity, not positional identity: reordering
                  // or inserting bottom shortcuts must reuse the existing tab
                  // State instead of rebuilding an already-warmed page.
                  ? TickerMode(
                      key: ValueKey('lazy-tab-${tab.id}'),
                      enabled: index == selectedIndex,
                      child: ExcludeFocus(
                        excluding: index != selectedIndex,
                        child: widget.builder(tab),
                      ),
                    )
                  : const SizedBox.expand(),
        ],
      ),
    );
  }
}

class _PhoneRootTabShell extends StatefulWidget {
  const _PhoneRootTabShell({
    required this.tabId,
    required this.isBranchRoot,
    required this.onSelectId,
    required this.onEditShortcuts,
    required this.onClearUnread,
    required this.root,
  });

  final String tabId;
  final bool isBranchRoot;
  final ValueChanged<String> onSelectId;
  final VoidCallback onEditShortcuts;
  final VoidCallback onClearUnread;
  final Widget root;

  @override
  State<_PhoneRootTabShell> createState() => _PhoneRootTabShellState();
}

class _PhoneRootTabShellState extends State<_PhoneRootTabShell> {
  late final glass.GlassTabBarMinimizeController _minimizeController;
  bool? _trackedShowBar;
  bool _barAnimating = false;
  Timer? _barSettleTimer;

  @override
  void initState() {
    super.initState();
    _minimizeController = glass.GlassTabBarMinimizeController(
      behavior: glass.GlassBarMinimizeBehavior.onScrollDown,
    );
  }

  @override
  void didUpdateWidget(covariant _PhoneRootTabShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabId != widget.tabId) _minimizeController.expand();
  }

  @override
  void dispose() {
    _barSettleTimer?.cancel();
    _minimizeController.dispose();
    super.dispose();
  }

  void _syncBarMotion(bool showBar) {
    if (_trackedShowBar == showBar) return;
    final isFirst = _trackedShowBar == null;
    _trackedShowBar = showBar;
    if (isFirst) return;
    // Synchronous so this build already disables blur while the bar slides.
    _barAnimating = true;
    _barSettleTimer?.cancel();
    _barSettleTimer = Timer(AppDuration.fast, () {
      if (!mounted) return;
      setState(() => _barAnimating = false);
    });
  }

  List<_MainTabItem> _visibleTabs(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final shortcuts = [
      ...theme.visibleBottomShortcuts(),
      if (theme.wideShortcuts.contains(widget.tabId)) widget.tabId,
    ];
    return [
      const _MainTabItem(
        BottomTabIds.messages,
        AppStringKeys.tabMessages,
        HeroAppIcons.solidMessage,
      ),
      for (final id in shortcuts)
        if (BottomTabCatalog.resolve(id) case final dest?)
          if (!(theme.hideArchivedChats && id == BottomTabIds.archived))
            _MainTabItem(id, dest.labelKey, dest.icon),
    ];
  }

  Future<void> _showTabActions(_MainTabItem item) async {
    if (item.isMessages ||
        context.read<ThemeController>().wideShortcuts.contains(item.id)) {
      widget.onEditShortcuts();
      return;
    }
    final action = await showAdaptiveSheet<String>(
      context: context,
      builder: (sheetContext) {
        final c = sheetContext.colors;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: AppIcon(
                  HeroAppIcons.arrowsRotate,
                  color: c.textPrimary,
                ),
                title: Text(
                  AppStrings.t(AppStringKeys.bottomShortcutReplace),
                  style: AppTextStyle.body(c.textPrimary),
                ),
                onTap: () => Navigator.pop(sheetContext, 'replace'),
              ),
              ListTile(
                leading: AppIcon(HeroAppIcons.trash, color: c.textPrimary),
                title: Text(
                  AppStrings.t(AppStringKeys.bottomShortcutRemove),
                  style: AppTextStyle.body(c.textPrimary),
                ),
                onTap: () => Navigator.pop(sheetContext, 'remove'),
              ),
              ListTile(
                leading: AppIcon(HeroAppIcons.gear, color: c.textPrimary),
                title: Text(
                  AppStrings.t(AppStringKeys.bottomShortcutEditAll),
                  style: AppTextStyle.body(c.textPrimary),
                ),
                onTap: () => Navigator.pop(sheetContext, 'editAll'),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == 'replace') {
      await BottomShortcutsEditor.pickDestination(context, replacing: item.id);
      return;
    }
    if (action == 'remove') {
      final theme = context.read<ThemeController>();
      theme.bottomShortcuts = [
        for (final id in theme.bottomShortcuts)
          if (id != item.id) id,
      ];
      return;
    }
    widget.onEditShortcuts();
  }

  @override
  Widget build(BuildContext context) {
    if (usesSplitLayout(context)) return widget.root;
    final theme = context.watch<ThemeController>();
    final tabs = _visibleTabs(context);
    final selection = tabs.indexWhere((tab) => tab.id == widget.tabId);
    if (selection < 0) return widget.root;
    final mq = MediaQuery.of(context);
    final showBar =
        tabs.length > 1 && widget.isBranchRoot && mq.viewInsets.bottom == 0;
    _syncBarMotion(showBar);
    final bottomClearance = showBar
        ? AppMetric.floatingTabBarClearance + mq.padding.bottom
        : mq.padding.bottom;
    return Stack(
      fit: StackFit.expand,
      children: [
        MediaQuery(
          data: mq.copyWith(
            padding: mq.padding.copyWith(bottom: bottomClearance),
            viewPadding: mq.viewPadding.copyWith(bottom: bottomClearance),
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              _minimizeController.handleNotification(notification);
              return false;
            },
            child: widget.root,
          ),
        ),
        AnimatedPositioned(
          duration: AppMotion.duration(context, AppDuration.fast),
          curve: Curves.easeOutCubic,
          left: 0,
          right: 0,
          bottom: showBar
              ? 0
              : -(AppMetric.tabBarHeight + mq.padding.bottom + 16),
          child: SafeArea(
            top: false,
            child: _FloatingTabBar(
              selection: selection,
              onSelectId: widget.onSelectId,
              onLongPressItem: _showTabActions,
              items: tabs,
              onClearUnread: widget.onClearUnread,
              unread: context.watch<UnreadBadgeModel>().countFor(
                theme.unreadBadgeMode,
              ),
              minimizeController: _minimizeController,
              // Prefer false while translating — Impeller blur trails
              // AnimatedPositioned motion.
              enableBlur: !_barAnimating,
              active: showBar,
            ),
          ),
        ),
      ],
    );
  }
}

/// Floating liquid-glass capsule tab bar.
class _FloatingTabBar extends StatefulWidget {
  const _FloatingTabBar({
    required this.selection,
    required this.onSelectId,
    required this.onLongPressItem,
    required this.onClearUnread,
    required this.items,
    required this.unread,
    this.minimizeController,
    this.embedded = false,
    this.enableBlur = true,
    this.active = true,
  });
  final int selection;
  final ValueChanged<String> onSelectId;
  final ValueChanged<_MainTabItem> onLongPressItem;
  final VoidCallback onClearUnread;
  final List<_MainTabItem> items;
  final int unread;
  final glass.GlassTabBarMinimizeController? minimizeController;

  /// When true, bar sits inside a frosted sidebar (tighter margins).
  final bool embedded;
  final bool enableBlur;
  final bool active;

  @override
  State<_FloatingTabBar> createState() => _FloatingTabBarState();
}

class _FloatingTabBarState extends State<_FloatingTabBar> {
  @override
  Widget build(BuildContext context) {
    // GlassTabBar owns the Dock shell. A second focus-edge painter around
    // the whole bar produces an inset duplicate capsule in immersive mode.
    return _buildBar(context);
  }

  Widget _buildBar(BuildContext context) {
    final style = glassStyleOf(context);
    final tabs = [
      for (final item in widget.items)
        glass.GlassTab(
          icon: _DockTabContent(
            minimizeController: widget.minimizeController,
            item: item,
            unread: widget.unread,
            selected: false,
            onLongPress: () => widget.onLongPressItem(item),
            onClearUnread: widget.onClearUnread,
          ),
          activeIcon: _DockTabContent(
            minimizeController: widget.minimizeController,
            item: item,
            unread: widget.unread,
            selected: true,
            onLongPress: () => widget.onLongPressItem(item),
            onClearUnread: widget.onClearUnread,
          ),
          semanticLabel: item.label.l10n(context),
        ),
    ];
    void select(int index) {
      widget.minimizeController?.expand();
      widget.onSelectId(widget.items[index].id);
    }

    if (style.isReduced || MediaQuery.highContrastOf(context)) {
      return Padding(
        padding: widget.embedded
            ? const EdgeInsets.symmetric(
                horizontal: AppChromeLayout.dockInset,
                vertical: AppChromeLayout.dockVerticalInset,
              )
            : const EdgeInsets.all(12),
        child: Material(
          color: opaqueSurfaceColor(context),
          borderRadius: BorderRadius.circular(32),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: widget.embedded ? AppChromeLayout.dockHeight : 64,
            child: Stack(
              children: [
                _OpaqueDockIndicator(
                  selection: widget.selection,
                  itemCount: widget.items.length,
                ),
                Row(
                  children: [
                    for (var i = 0; i < widget.items.length; i++)
                      Expanded(
                        child: Tooltip(
                          message: style.isReduced
                              ? ''
                              : widget.items[i].label.l10n(context),
                          child: InkWell(
                            // Power-save keeps selection and keyboard focus,
                            // without painting a rectangular pointer highlight.
                            hoverColor: style.isReduced
                                ? Colors.transparent
                                : null,
                            onTap: () => select(i),
                            child: Semantics(
                              label: style.isReduced
                                  ? widget.items[i].label.l10n(context)
                                  : null,
                              button: true,
                              selected: i == widget.selection,
                              child: SizedBox.expand(
                                child: Center(
                                  child: IconTheme(
                                    data: IconThemeData(
                                      color: i == widget.selection
                                          ? context.colors.action
                                          : context.colors.textSecondary,
                                      size: 28,
                                    ),
                                    child: _DockTabContent(
                                      item: widget.items[i],
                                      unread: widget.unread,
                                      selected: i == widget.selection,
                                      onLongPress: () => widget.onLongPressItem(
                                        widget.items[i],
                                      ),
                                      onClearUnread: widget.onClearUnread,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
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

    final bar = NavoGlassBottomBar(
      tabs: tabs,
      selectedIndex: widget.selection,
      onSelected: select,
      embedded: widget.embedded,
      enableBlur: widget.enableBlur,
      minimizeController: widget.minimizeController,
    );
    if (widget.embedded) return bar;
    final minimizeController = widget.minimizeController!;
    return ListenableBuilder(
      listenable: minimizeController,
      child: bar,
      builder: (context, child) => NavoGlassFlowSurface(
        // GlassTabBar collapses its own shell to the selected icon, but this
        // outer painter still occupies the expanded bar's full render box.
        // Remove that expanded flow edge while minimized so it cannot cover
        // the chat list; expanding the controller restores it immediately.
        enabled: widget.active && !minimizeController.minimized,
        borderRadius: const BorderRadius.all(Radius.circular(32)),
        insets: const EdgeInsets.symmetric(
          horizontal: AppMetric.floatingChromeInset,
          vertical: AppMetric.floatingChromeBottomGap,
        ),
        child: child!,
      ),
    );
  }
}

/// Shader-free counterpart of the moving glass pill used by the power-save
/// and high-contrast paths.
class _OpaqueDockIndicator extends StatelessWidget {
  const _OpaqueDockIndicator({
    required this.selection,
    required this.itemCount,
  });

  final int selection;
  final int itemCount;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tabWidth = constraints.maxWidth / itemCount;
          return Stack(
            children: [
              AnimatedPositionedDirectional(
                key: const ValueKey('dock-opaque-indicator'),
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 260),
                ),
                curve: const Cubic(.2, .78, .25, 1.1),
                start: tabWidth * selection + 4,
                top: 4,
                bottom: 4,
                width: math.max(0, tabWidth - 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.black.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(9999),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Content inside the package-owned tab item.
///
/// The dock owns a stable contrast backer, so its foreground follows the app
/// theme instead of the wallpaper sample behind it. This prevents light-mode
/// glass from resolving white labels on a nearly white surface.
class _DockTabContent extends StatelessWidget {
  const _DockTabContent({
    required this.item,
    required this.unread,
    required this.selected,
    required this.onLongPress,
    required this.onClearUnread,
    this.minimizeController,
  });

  final _MainTabItem item;
  final int unread;
  final bool selected;
  final VoidCallback onLongPress;
  final VoidCallback onClearUnread;
  final glass.GlassTabBarMinimizeController? minimizeController;

  @override
  Widget build(BuildContext context) {
    final controller = minimizeController;
    if (controller == null) return _build(context, false);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _build(context, controller.minimized),
    );
  }

  Widget _build(BuildContext context, bool compact) {
    if (compact) {
      return Semantics(
        label: item.label.l10n(context),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: onLongPress,
          onSecondaryTap: onLongPress,
          child: CompactDockIcon(
            icon: item.icon.data,
            unread: item.isMessages ? unread : 0,
          ),
        ),
      );
    }
    final foreground =
        IconTheme.of(context).color ??
        (selected ? context.colors.action : context.colors.textSecondary);
    final icon = Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(item.icon.data),
        if (item.isMessages && unread > 0)
          Positioned(
            right: -8,
            top: -6,
            child: UnreadBadge(count: unread, onClear: onClearUnread),
          ),
      ],
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          icon,
          const SizedBox(height: 1),
          Text(
            item.label.l10n(context),
            maxLines: 1,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: DefaultTextStyle.of(context).style.copyWith(
              color: foreground,
              fontSize: 11,
              height: 1.1,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

const _messagesTab = _MainTabItem(
  BottomTabIds.messages,
  AppStringKeys.tabMessages,
  HeroAppIcons.solidMessage,
);

List<_MainTabItem> _visibleTabs(ThemeController theme) {
  final shortcuts = theme.visibleBottomShortcuts();
  return [
    _messagesTab,
    for (final id in shortcuts)
      if (BottomTabCatalog.resolve(id) case final dest?)
        if (!(theme.hideArchivedChats && id == BottomTabIds.archived))
          _MainTabItem(id, dest.labelKey, dest.icon),
  ];
}

List<_MainTabItem> _extras(ThemeController theme) => [
  for (final id in theme.wideShortcuts)
    if (!(theme.hideArchivedChats && id == BottomTabIds.archived))
      if (BottomTabCatalog.resolve(id) case final d?)
        _MainTabItem(id, d.labelKey, d.icon),
];

/// Every split layout uses the same bottom dock. Keep core shortcuts in
/// their original slots and only collapse the extra destinations.
class NavoSidebarDock extends StatelessWidget {
  const NavoSidebarDock({
    super.key,
    required this.active,
    required this.unread,
    required this.onSelect,
    required this.onEdit,
    required this.onClearUnread,
  });
  final String active;
  final int unread;
  final ValueChanged<String> onSelect;
  final VoidCallback onEdit;
  final VoidCallback onClearUnread;

  static const _edit = 'edit-shortcuts';

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final core = _visibleTabs(theme);
    final extra = _extras(theme);
    final labelWidth = MediaQuery.textScalerOf(context).scale(11);
    return LayoutBuilder(
      builder: (context, box) {
        const menuSpace = 48.0;
        final available =
            box.maxWidth - menuSpace - AppChromeLayout.dockInset * 2;
        final slots = (available / math.max(60, labelWidth * 5.5)).floor();
        final tabs = [...core, ...extra.take(math.max(0, slots - core.length))];
        final current = extra.where((item) => item.id == active).firstOrNull;
        if (current != null && !tabs.contains(current)) {
          if (tabs.length > core.length) tabs.removeLast();
          tabs.add(current);
        }
        final index = tabs.indexWhere((tab) => tab.id == active);
        return Row(
          children: [
            Expanded(
              child: _FloatingTabBar(
                selection: math.max(0, index),
                onSelectId: onSelect,
                onLongPressItem: (_) => onEdit(),
                items: tabs,
                onClearUnread: onClearUnread,
                unread: unread,
                embedded: true,
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: GlassPopupMenu<String>(
                key: const ValueKey('sidebar-dock-more'),
                tooltip: AppStrings.t(AppStringKeys.chatMenuMore),
                trigger: Icon(
                  NavoGlyph.ellipsis,
                  color: context.colors.linkBlue,
                  size: 24,
                ),
                items: [
                  for (final tab in extra)
                    NavoMenuItem<String>(
                      title: tab.label.l10n(context),
                      value: tab.id,
                      icon: AppIcon(tab.icon, size: 20),
                      trailing: active == tab.id
                          ? Icon(
                              NavoGlyph.check,
                              color: context.colors.linkBlue,
                            )
                          : null,
                    ),
                  NavoMenuItem<String>(
                    title: AppStrings.t(AppStringKeys.bottomShortcutsTitle),
                    value: _edit,
                    icon: const Icon(NavoGlyph.sliders, size: 20),
                  ),
                ],
                onSelected: (id) {
                  if (id == _edit) {
                    onEdit();
                  } else {
                    onSelect(id);
                  }
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
