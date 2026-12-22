import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../call_device_policy.dart';
import '../call_media_devices.dart';
import '../call_session_coordinator.dart';
import 'group_call_media_engine.dart';
import 'group_call_platform_policy.dart';
import 'group_call_store.dart';

typedef GroupCallQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>, int);

/// macOS has no permission_handler implementation in this application.
/// Request through the same native bridge that owns capture instead.
Future<bool> requestGroupCallPermission(
  GroupCallMediaEngine engine,
  Permission permission,
) async {
  return requestCallCapturePermission(
    permission,
    nativeRequest: (kind) async =>
        await engine.command('requestPermission', {'kind': kind}) == true,
  );
}

class _PresentationAttempt {
  bool cancelled = false;
  bool interrupted = false;
  bool serverStarted = false;
}

class GroupCallSharingException implements Exception {
  const GroupCallSharingException(this.stage, this.cause);
  final String stage;
  final Object cause;
}

enum GroupCallPhase {
  idle,
  preparing,
  joining,
  connected,
  reconnecting,
  leaving,
  ended,
  failed,
}

class GroupCallManager extends ChangeNotifier with WidgetsBindingObserver {
  GroupCallManager({
    GroupCallMediaEngine? engine,
    GroupCallQuery? query,
    CallSessionCoordinator? coordinator,
  }) : engine = engine ?? NativeGroupCallMediaEngine(),
       query =
           query ??
           ((request, client) => TdClient.shared.queryTo(
             request,
             client,
             refresh:
                 request['@type'] == 'getGroupCall' &&
                 TdClient.shared.cachedRead(request, clientId: client) == null,
           )),
       coordinator = coordinator ?? CallSessionCoordinator.shared;
  static final shared = GroupCallManager();
  final GroupCallMediaEngine engine;
  final GroupCallQuery query;
  final CallSessionCoordinator coordinator;
  final store = GroupCallStore();
  StreamSubscription? _tdSub, _mediaSub, _accountSub;
  Future<void>? _joining, _leaving, _sharingWork;
  Future<Map<String, dynamic>>? _creating;
  Future<void> _controlWork = Future.value();
  int _pendingControls = 0;
  bool get controlsBusy => _pendingControls > 0;
  int slot = 0, clientId = 0, chatId = 0, groupCallId = 0, generation = 0;
  GroupCallPhase phase = GroupCallPhase.idle;
  bool expanded = true, muted = true, videoEnabled = false, sharing = false;
  bool _background = false, _disposed = false, _rejoining = false;
  bool speaker = false;
  bool _joinRequested = false;
  bool? _handRaised;
  bool handBusy = false;
  bool get handRaised =>
      _handRaised ?? store.self?.boolean('is_hand_raised') ?? false;
  bool _allowRejoin = true;
  _PresentationAttempt? _presentation;
  Future<void>? _stoppingShare;
  bool get startingShare =>
      _sharingWork != null && _presentation?.cancelled == false && !sharing;
  int _rejoinAttempts = 0;
  String title = '', inviteHash = '', error = '';
  String? pinned;
  int videoPage = 0;
  Map<String, dynamic>? participantId;
  final Map<String, Map<String, dynamic>> textures = {};
  final Map<String, Map<String, dynamic>> _subscribed = {};
  final Set<String> _parts = {};
  Future<void> _subscriptionWork = Future.value();
  bool _syncQueued = false;
  bool get active =>
      phase != GroupCallPhase.idle &&
      phase != GroupCallPhase.ended &&
      phase != GroupCallPhase.failed;
  int get videoLimit => CallDevicePolicy.current.remoteVideoLimit;
  int get _videoPageStride {
    final prioritized = store
        .videos(pinned: pinned, limit: videoLimit)
        .where((v) => v['endpoint_id'] == pinned || v['screen'] == true)
        .length;
    return (videoLimit - prioritized).clamp(1, videoLimit);
  }

  List<Map<String, dynamic>> _videosForPage(int page) => store.videos(
    pinned: pinned,
    offset: page * _videoPageStride,
    limit: videoLimit,
  );
  List<Map<String, dynamic>> get visibleVideos =>
      _background ? [] : _videosForPage(videoPage);
  bool get hasMoreVideos {
    final current = visibleVideos.map((v) => v['endpoint_id']).toSet();
    return _videosForPage(
      videoPage + 1,
    ).any((v) => !current.contains(v['endpoint_id']));
  }

  static bool get releaseEnabled =>
      groupCallsEnabledForPlatform(defaultTargetPlatform);
  void start() {
    if (_disposed || _tdSub != null) return;
    WidgetsBinding.instance.addObserver(this);
    _accountSub = TdClient.shared.onActiveClientChanged.listen((client) {
      if (active && client != clientId) _runInBackground(leave());
    });
    _tdSub = TdClient.shared.subscribeAll().listen((e) {
      if (e.slot == slot && e.clientId == clientId) handleUpdate(e.update);
    });
    _mediaSub = engine.events.listen(
      handleMediaEvent,
      onError: (_) {
        if (active) {
          error = 'media_unavailable';
          phase = GroupCallPhase.failed;
          _runInBackground(leave());
        }
      },
    );
  }

  void _runInBackground(Future<dynamic> operation) {
    unawaited(
      operation.then<void>((_) {}).catchError((
        Object failure,
        StackTrace stack,
      ) {
        if (active) {
          error = 'connection_failed';
          changed();
        }
      }),
    );
  }

  void changed() {
    if (!_disposed) notifyListeners();
  }

  Future<Map<String, dynamic>> request(
    String type, [
    Map<String, dynamic> args = const {},
  ]) => query({'@type': type, ...args}, clientId);
  Future<Map<String, dynamic>> action(
    String type, [
    Map<String, dynamic> args = const {},
  ]) => request(type, {'group_call_id': groupCallId, ...args});
  bool current(int epoch) =>
      epoch == generation && !_disposed && phase != GroupCallPhase.leaving;

  Future<void> join({
    required int accountSlot,
    required int accountClientId,
    required int targetChatId,
    required int callId,
    String name = '',
    Map<String, dynamic>? identity,
    String hash = '',
  }) {
    if (_disposed ||
        _leaving != null ||
        (phase == GroupCallPhase.failed && coordinator.owns(this))) {
      return Future.error(StateError('call_in_progress'));
    }
    if (callId <= 0 ||
        targetChatId == 0 ||
        accountClientId == 0 ||
        (_tdSub != null &&
            !TdClient.shared.isClientActiveForSlot(
              accountSlot,
              accountClientId,
            ))) {
      return Future.error(StateError('call_not_active'));
    }
    final sameCall =
        slot == accountSlot &&
        clientId == accountClientId &&
        chatId == targetChatId &&
        groupCallId == callId;
    if (_joining != null) {
      if (!sameCall) return Future.error(StateError('call_in_progress'));
      return _joining!;
    }
    if (active && sameCall) {
      expanded = true;
      changed();
      return Future.value();
    }
    late final Future<void> task;
    task =
        _join(
          accountSlot,
          accountClientId,
          targetChatId,
          callId,
          name,
          identity,
          hash,
        ).whenComplete(() {
          if (identical(_joining, task)) _joining = null;
        });
    _joining = task;
    return task;
  }

  static (int, String) _joinPayload(Map<String, dynamic> params) {
    final source = params['audio_source_id'];
    final payload = params.str('payload');
    if (source is! int ||
        source == 0 ||
        source < -2147483648 ||
        source > 2147483647 ||
        payload == null ||
        payload.trim().isEmpty) {
      throw StateError('media_initialization_failed');
    }
    return (source, payload);
  }

  Future<void> _join(
    int accountSlot,
    int accountClientId,
    int targetChatId,
    int callId,
    String name,
    Map<String, dynamic>? identity,
    String hash,
  ) async {
    if (active || _leaving != null || !coordinator.claim(this, leave)) {
      throw StateError('call_in_progress');
    }
    final epoch = ++generation;
    _allowRejoin = true;
    if (!_rejoining) _rejoinAttempts = 0;
    videoPage = 0;
    pinned = null;
    slot = accountSlot;
    clientId = accountClientId;
    chatId = targetChatId;
    groupCallId = callId;
    _joinRequested = false;
    title = name;
    participantId = identity;
    inviteHash = hash;
    store.reset();
    textures.clear();
    _subscribed.clear();
    _parts.clear();
    _controlWork = Future.value();
    _pendingControls = 0;
    speaker = false;
    muted = true;
    videoEnabled = false;
    sharing = false;
    _handRaised = null;
    handBusy = false;
    expanded = true;
    error = '';
    phase = GroupCallPhase.preparing;
    changed();
    try {
      await coordinator.prepareMedia();
      if (!current(epoch)) return;
      if (!releaseEnabled) throw StateError('feature_disabled');
      await requireGroupCallMedia(engine);
      if (!current(epoch)) return;
      final info = await action('getGroupCall');
      if (!current(epoch)) return;
      store.updateCall(info);
      // Conferences and live stories require different TDLib methods and media.
      if (info.integer('id') != callId ||
          info.boolean('is_video_chat') != true ||
          info.boolean('is_live_story') == true ||
          info.integer('scheduled_start_date') != 0 ||
          info.boolean('is_active') != true) {
        throw StateError('call_not_active');
      }
      if ((info.str('title') ?? '').isNotEmpty) title = info.str('title')!;
      final creation = _creating = engine.create(epoch);
      final Map<String, dynamic> params;
      try {
        params = await creation;
      } finally {
        if (identical(_creating, creation)) _creating = null;
      }
      if (!current(epoch)) return;
      final (source, payload) = _joinPayload(params);
      phase = GroupCallPhase.joining;
      changed();
      if (!current(epoch)) return;
      _joinRequested = true;
      final response = await action('joinVideoChat', {
        'participant_id': participantId,
        'join_parameters': {
          '@type': 'groupCallJoinParameters',
          'audio_source_id': source,
          'payload': payload,
          'is_muted': true,
          'is_my_video_enabled': false,
        },
        'invite_hash': inviteHash,
      });
      if (!current(epoch)) return;
      final answer = response.str('text');
      if (answer == null || answer.trim().isEmpty) {
        throw StateError('connection_failed');
      }
      await engine.connect(answer);
      if (!current(epoch)) return;
      await engine.command('setMuted', {'muted': true});
      if (!current(epoch)) return;
      await action('loadGroupCallParticipants', {'limit': 100});
    } catch (e) {
      if (current(epoch)) {
        error = e is StateError ? e.message.toString() : 'connection_failed';
        await _beginLeave(joinFailed: true);
      }
      rethrow;
    }
  }

  void handleUpdate(Map<String, dynamic> update) {
    if (!active || _disposed || phase == GroupCallPhase.leaving) return;
    if (update.integer('group_call_id') != groupCallId &&
        update.obj('group_call')?.integer('id') != groupCallId) {
      return;
    }
    switch (update.type) {
      case 'updateGroupCall':
        final info = update.obj('group_call');
        if (info == null) return;
        final changedToStream =
            store.call.isNotEmpty &&
            !store.isRtmp &&
            info.boolean('is_rtmp_stream') == true;
        store.updateCall(info);
        title = info.str('title') ?? title;
        // Switching to a broadcast invalidates the publisher's media session.
        // Video capacity alone can reach zero while we are still publishing.
        if (changedToStream || info.boolean('is_active') == false) {
          _runInBackground(leave());
        } else if (info.boolean('need_rejoin') == true && active) {
          _runInBackground(_rejoin());
        } else if (phase == GroupCallPhase.connected &&
            info.boolean('is_joined') == false) {
          _runInBackground(leave());
        }
      case 'updateGroupCallParticipant':
        final p = update.obj('participant');
        if (p != null) {
          store.updateParticipant(p);
          if (p.boolean('is_current_user') == true) {
            _handRaised = p.boolean('is_hand_raised') ?? false;
            if (!store.canSpeak) {
              if (videoEnabled) _runInBackground(setVideo(false));
              if (sharing || startingShare) _runInBackground(setSharing(null));
            }
          }
          if (p.boolean('is_current_user') == true &&
              p.boolean('is_muted_for_all_users') == true &&
              !muted) {
            muted = true;
            _runInBackground(engine.command('setMuted', {'muted': true}));
          }
          if (!_syncQueued) _runInBackground(syncSubscriptions());
        }
    }
    changed();
  }

  void handleMediaEvent(Map<String, dynamic> event) {
    if (event.integer('session') != generation ||
        !active ||
        !current(generation))
      return;
    switch (event.str('type')) {
      case 'state':
        final state = event.str('state')?.toLowerCase();
        if (state == 'connected') {
          phase = GroupCallPhase.connected;
          _rejoinAttempts = 0;
          error = '';
          if (!_syncQueued) _runInBackground(syncSubscriptions());
        } else if (state == 'connecting' && phase == GroupCallPhase.connected) {
          phase = GroupCallPhase.reconnecting;
        } else if (state == 'closed') {
          _runInBackground(leave());
        } else if (state == 'failed' || state == 'timeout') {
          _runInBackground(_rejoin());
        }
      case 'screenShareStopped':
        _interruptPresentation();
      case 'presentationState':
        final state = event.str('state')?.toLowerCase();
        // Presentation has its own connection. Invalidate an unfinished start
        // as soon as the transport closes, without touching the main call.
        if (state == 'failed' || state == 'timeout' || state == 'closed') {
          _interruptPresentation(errorState: state != 'closed');
        }
      case 'videoSize':
        final endpoint = event.str('endpoint') ?? '';
        if (endpoint == 'local_screen' && !sharing && !startingShare) {
          return;
        }
        textures[endpoint] = event;
        if (error == 'stream_waiting') error = '';
      case 'broadcastTime':
        _runInBackground(_broadcastTime(generation));
        return;
      case 'broadcastPart':
        _runInBackground(_broadcastPart(event, generation));
        return;
      case 'error':
        error = 'connection_failed';
    }
    changed();
  }

  Future<void> _rejoin() async {
    if (_rejoining || !active || phase == GroupCallPhase.leaving) return;
    if (!_allowRejoin) return;
    if (++_rejoinAttempts > 3) {
      error = 'connection_failed';
      await leave();
      return;
    }
    _rejoining = true;
    final oldSlot = slot,
        oldClient = clientId,
        oldChat = chatId,
        oldCall = groupCallId;
    final oldIdentity = participantId, oldHash = inviteHash, oldTitle = title;
    try {
      await leave(forRejoin: true);
      await Future<void>.delayed(Duration(milliseconds: 500 * _rejoinAttempts));
      if (!_allowRejoin ||
          _disposed ||
          (_tdSub != null &&
              !TdClient.shared.isClientActiveForSlot(oldSlot, oldClient))) {
        return;
      }
      await join(
        accountSlot: oldSlot,
        accountClientId: oldClient,
        targetChatId: oldChat,
        callId: oldCall,
        identity: oldIdentity,
        hash: oldHash,
        name: oldTitle,
      );
    } catch (_) {
      error = 'connection_failed';
      changed();
    } finally {
      _rejoining = false;
    }
  }

  int? _timeRequestEpoch;
  Future<void> _broadcastTime(int epoch) async {
    if (_timeRequestEpoch == epoch) return;
    _timeRequestEpoch = epoch;
    try {
      while (current(epoch) && active) {
        try {
          final result = await action('getGroupCallStreams');
          if (!current(epoch)) return;
          final streams = (result['streams'] as List? ?? []).cast<Map>();
          final time = streams.isEmpty
              ? 0
              : (streams.first['time_offset'] as num?)?.toInt() ?? 0;
          if (time > 0) {
            await engine.command('broadcastTime', {'timestamp': time});
            return;
          }
        } catch (failure) {
          if (!current(epoch)) return;
          if (failure is TdError && failure.message.contains('FORBIDDEN')) {
            _runInBackground(leave());
            return;
          }
          error = 'stream_waiting';
          changed();
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    } finally {
      if (_timeRequestEpoch == epoch) _timeRequestEpoch = null;
    }
  }

  Future<void> _broadcastPart(Map<String, dynamic> event, int epoch) async {
    final key = '$epoch:${event['segmentId']}:${event['partId']}';
    if (_parts.contains(key)) return;
    if (_parts.length >= 8) {
      if (current(epoch)) {
        await engine.command('broadcastPart', {...event, 'status': 0});
      }
      return;
    }
    _parts.add(key);
    try {
      final data = await action('getGroupCallStreamSegment', {
        'time_offset': event['timestamp'],
        'scale': 0,
        'channel_id': event['channelId'],
        'video_quality': {
          '@type': switch (event.integer('quality')) {
            1 => 'groupCallVideoQualityThumbnail',
            2 => 'groupCallVideoQualityMedium',
            _ => 'groupCallVideoQualityFull',
          },
        },
      });
      if (!current(epoch)) return;
      final encoded = data.str('data') ?? '';
      if (encoded.length > 24 * 1024 * 1024) {
        throw StateError('segment_too_large');
      }
      final bytes = base64Decode(encoded);
      await engine.command('broadcastPart', {
        ...event,
        'status': 2,
        'data': bytes,
      });
    } catch (e) {
      if (!current(epoch)) return;
      if (e is TdError && e.message.contains('FORBIDDEN')) {
        _runInBackground(leave());
      } else if (e is TdError && e.message.contains('JOIN_MISSING')) {
        _runInBackground(_rejoin());
      } else {
        await engine.command('broadcastPart', {
          ...event,
          'status':
              e is TdError &&
                  (e.message.contains('TIME_TOO_BIG') ||
                      e.message.contains('FLOOD_WAIT'))
              ? 0
              : 1,
        });
      }
    } finally {
      _parts.remove(key);
    }
  }

  Future<void> syncSubscriptions() {
    // A participant batch needs one diff. While a native operation is in
    // progress allow one follow-up diff against the latest visible page.
    if (_syncQueued) return _subscriptionWork;
    _syncQueued = true;
    final epoch = generation;
    _subscriptionWork = _subscriptionWork.catchError((_) {}).then((_) async {
      _syncQueued = false;
      if (!current(epoch) || !active) return;
      final wanted = {for (final v in visibleVideos) v.str('endpoint_id')!: v};
      for (final endpoint in _subscribed.keys.toList()) {
        if (!wanted.containsKey(endpoint)) {
          await engine.command('removeVideo', {'endpoint': endpoint});
          if (!current(epoch)) return;
          _subscribed.remove(endpoint);
          textures.remove(endpoint);
        }
      }
      for (final entry in wanted.entries) {
        if (!current(epoch)) return;
        if (_subscribed[entry.key]?.toString() == entry.value.toString()) {
          continue;
        }
        if (_subscribed.containsKey(entry.key)) {
          await engine.command('removeVideo', {'endpoint': entry.key});
          if (!current(epoch)) return;
          _subscribed.remove(entry.key);
          textures.remove(entry.key);
        }
        if (!current(epoch)) return;
        await engine.command('addVideo', {
          'endpoint': entry.key,
          'source_groups': entry.value['source_groups'],
        });
        if (!current(epoch)) return;
        _subscribed[entry.key] = entry.value;
      }
    });
    return _subscriptionWork;
  }

  Future<String> inviteLink() async {
    final epoch = generation;
    String link;
    try {
      final result = await action('getVideoChatInviteLink', {
        'can_self_unmute': false,
      });
      link = result.str('url') ?? '';
    } on TdError {
      // TDLib only offers video-chat invite links for public chats. Reuse the
      // existing primary chat invite for private chats, without creating a link.
      if (!current(epoch)) throw StateError('call_not_active');
      final chat = await request('getChat', {'chat_id': chatId});
      if (!current(epoch)) throw StateError('call_not_active');
      final type = chat.obj('type');
      final supergroup = type?.type == 'chatTypeSupergroup';
      final info = await request(
        supergroup ? 'getSupergroupFullInfo' : 'getBasicGroupFullInfo',
        {
          supergroup ? 'supergroup_id' : 'basic_group_id':
              type?[supergroup ? 'supergroup_id' : 'basic_group_id'],
        },
      );
      link = info.obj('invite_link')?.str('invite_link') ?? '';
    }
    if (!current(epoch)) throw StateError('call_not_active');
    if (link.isEmpty) throw StateError('admin_required');
    return link;
  }

  /// Mutations from main and independent windows share one ordered control
  /// path. A queued command retains its generation and cannot affect a new call.
  Future<void> _control(Future<void> Function(int epoch) operation) {
    final epoch = generation;
    if (!active || phase == GroupCallPhase.preparing || !current(epoch))
      return Future.value();
    _pendingControls++;
    final work = _controlWork
        .then((_) async {
          if (current(epoch) && active) await operation(epoch);
        })
        .whenComplete(() {
          if (current(epoch)) {
            _pendingControls--;
            changed();
          }
        });
    _controlWork = work.catchError((Object _) {});
    changed();
    return work;
  }

  Future<List<Map<String, dynamic>>> listCameraDevices() async {
    final epoch = generation;
    if (!active || !CallDevicePolicy.current.cameraSelection) return const [];
    final devices = await engine.command('listCameraDevices');
    return current(epoch) ? callMediaDevices(devices) : const [];
  }

  Future<void> selectCamera(String id) => _control((epoch) async {
    // An active publisher can change devices without taking another video slot.
    final allowed = videoEnabled ? store.canSpeak : store.canBroadcastVideo;
    if (!CallDevicePolicy.current.cameraSelection || !allowed) {
      throw StateError('video_unavailable');
    }
    await engine.command('selectCamera', {'deviceId': id});
  });

  Future<void> switchCamera() => _control((epoch) async {
    if (videoEnabled && CallDevicePolicy.current.cameraFlip && !store.isRtmp) {
      await engine.command('switchCamera');
    }
  });

  Future<void> setSpeaker(bool enabled) => _control((epoch) async {
    if (!CallDevicePolicy.current.speakerToggle) return;
    await engine.command('setSpeaker', {'enabled': enabled});
    if (current(epoch)) speaker = enabled;
  });

  Future<List<Map<String, dynamic>>> listScreenSources() async {
    final epoch = generation;
    if (!active || store.isRtmp || !CallDevicePolicy.current.screenSharing)
      return const [];
    final sources = await engine.command('listScreenSources');
    return current(epoch) ? callMediaDevices(sources, screens: true) : const [];
  }

  Future<Uint8List?> screenSourcePreview(String source, int width) async {
    final epoch = generation;
    if (!active || store.isRtmp || !CallDevicePolicy.current.screenSharing)
      return null;
    final bytes = await engine.command('getScreenSourcePreview', {
      'sourceId': source,
      'width': width.clamp(160, 1120),
    });
    return current(epoch) &&
            bytes is Uint8List &&
            bytes.length <= 8 * 1024 * 1024
        ? bytes
        : null;
  }

  Future<void> setMuted(bool value) =>
      _control((epoch) => _setMuted(value, epoch));

  Future<void> _setMuted(bool value, int epoch) async {
    if (!active || !current(epoch)) return;
    if (store.isRtmp || (!value && !store.canUnmute)) {
      throw StateError('raise_hand');
    }
    if (!value &&
        !await requestGroupCallPermission(engine, Permission.microphone)) {
      throw StateError('microphone_denied');
    }
    if (!current(epoch)) return;
    if (!value && !store.canSpeak) throw StateError('raise_hand');
    await action('toggleGroupCallParticipantIsMuted', {
      'participant_id': store.self?.obj('participant_id') ?? participantId,
      'is_muted': value,
    });
    if (!current(epoch)) return;
    try {
      if (!value && !store.canSpeak) throw StateError('raise_hand');
      await engine.command('setMuted', {'muted': value});
      if (current(epoch) && !value && !store.canSpeak)
        throw StateError('raise_hand');
    } catch (_) {
      if (current(epoch)) {
        muted = true;
        try {
          await engine.command('setMuted', {'muted': true});
        } catch (_) {}
        try {
          await action('toggleGroupCallParticipantIsMuted', {
            'participant_id':
                store.self?.obj('participant_id') ?? participantId,
            'is_muted': true,
          });
        } catch (_) {}
        changed();
      }
      rethrow;
    }
    if (!current(epoch)) return;
    muted = value;
    changed();
  }

  Future<void> toggleHandRaised() async {
    if (!active || store.isRtmp || handBusy) return;
    final epoch = generation;
    final value = !handRaised;
    handBusy = true;
    changed();
    try {
      await action('toggleGroupCallParticipantIsHandRaised', {
        'participant_id': store.self?.obj('participant_id') ?? participantId,
        'is_hand_raised': value,
      });
      if (current(epoch)) _handRaised = value;
    } finally {
      if (current(epoch)) {
        handBusy = false;
        changed();
      }
    }
  }

  Future<void> setVideo(bool value) =>
      _control((epoch) => _setVideo(value, epoch));

  Future<void> _setVideo(bool value, int epoch) async {
    final previous = videoEnabled;
    if (!active || !current(epoch)) return;
    if (store.isRtmp || (value && !store.canBroadcastVideo)) {
      throw StateError('video_unavailable');
    }
    if (value && !await requestGroupCallPermission(engine, Permission.camera)) {
      throw StateError('camera_denied');
    }
    if (!current(epoch)) return;
    if (value && !store.canBroadcastVideo) {
      throw StateError('video_unavailable');
    }
    await engine.command('setVideoEnabled', {'enabled': value && !_background});
    if (!current(epoch)) return;
    try {
      if (value && !store.canBroadcastVideo)
        throw StateError('video_unavailable');
      await action('toggleGroupCallIsMyVideoEnabled', {
        'is_my_video_enabled': value,
      });
      if (current(epoch) && value && !store.canBroadcastVideo)
        throw StateError('video_unavailable');
      if (value && _background && current(epoch)) {
        await action('toggleGroupCallIsMyVideoPaused', {
          'is_my_video_paused': true,
        });
      }
    } catch (_) {
      if (current(epoch)) {
        final restore = previous && store.canBroadcastVideo;
        await engine.command('setVideoEnabled', {
          'enabled': restore && !_background,
        });
        if (!restore) {
          videoEnabled = false;
          changed();
        }
      }
      rethrow;
    }
    if (!current(epoch)) return;
    videoEnabled = value;
    changed();
  }

  Future<void> setSharing(String? source) {
    final epoch = generation;
    if (!active || !current(epoch) || store.isRtmp) return Future.value();
    if (_stoppingShare != null) return _stoppingShare!;
    late final Future<void> work;
    if (source == null) {
      final attempt = _presentation;
      if (!sharing && (attempt == null || attempt.cancelled))
        return Future.value();
      final endRemote = sharing || attempt?.serverStarted == true;
      attempt?.cancelled = true;
      sharing = false;
      textures.remove('local_screen');
      work = _stopShare(epoch, endRemote).whenComplete(() {
        if (identical(_stoppingShare, work)) _stoppingShare = null;
      });
      _stoppingShare = work;
    } else {
      // Only starts are coalesced. A stop must interrupt even a system prompt.
      if (_sharingWork != null) return _sharingWork!;
      if (sharing) return Future.value();
      final attempt = _presentation = _PresentationAttempt();
      work = _startShare(source, epoch, attempt).whenComplete(() {
        if (identical(_sharingWork, work)) {
          _sharingWork = null;
          if (!sharing) _presentation = null;
          changed();
        }
      });
      _sharingWork = work;
    }
    changed();
    return work;
  }

  Future<void> _stopShare(int epoch, bool endRemote) async {
    try {
      await engine.command('stopScreenShare');
    } finally {
      if (current(epoch) && endRemote)
        await action('endGroupCallScreenSharing');
    }
  }

  Future<void> _startShare(
    String source,
    int epoch,
    _PresentationAttempt attempt,
  ) async {
    if (!store.canBroadcastVideo) throw StateError('video_unavailable');
    var stage = 'initialization';
    var serverRequested = false;
    bool canContinue() {
      if (!current(epoch)) return false;
      if (attempt.interrupted) {
        throw GroupCallSharingException(
          'connection',
          StateError('presentation_failed'),
        );
      }
      if (attempt.cancelled) return false;
      if (!store.canBroadcastVideo) throw StateError('video_unavailable');
      return true;
    }

    try {
      if (source == CallDevicePolicy.mobileScreen) {
        stage = 'capture';
        final granted = await engine.command('prepareScreenShare');
        if (!canContinue() || granted != true) return;
        stage = 'initialization';
      }
      final params = Map<String, dynamic>.from(
        await engine.command('initPresentation') as Map,
      );
      if (!canContinue()) return;
      final (audioSource, payload) = _joinPayload(params);
      stage = 'server';
      serverRequested = true;
      final response = await action('startGroupCallScreenSharing', {
        'audio_source_id': audioSource,
        'payload': payload,
      });
      if (!current(epoch)) return;
      attempt.serverStarted = true;
      if (attempt.cancelled) {
        // The stop already released local capture before TDLib accepted the
        // presentation. Only end it on the same call and account.
        await action('endGroupCallScreenSharing');
      }
      if (!canContinue()) return;
      final answer = response.str('text');
      if (answer == null || answer.trim().isEmpty) {
        throw StateError('connection_failed');
      }
      stage = 'connection';
      await engine.command('connectPresentation', {'payload': answer});
      if (!canContinue()) return;
      stage = 'capture';
      await engine.command('startScreenShare', {'sourceId': source});
      if (current(epoch) && attempt.cancelled) {
        // A native producer may have completed asynchronously after stop.
        await engine.command('stopScreenShare');
      }
      if (!canContinue()) return;
      sharing = true;
      changed();
    } catch (error, stack) {
      if (!current(epoch)) return;
      if (attempt.cancelled) {
        if (!attempt.interrupted) return;
      } else {
        attempt.cancelled = true;
        try {
          await _stopShare(epoch, serverRequested);
        } catch (_) {}
        if (current(epoch)) {
          sharing = false;
          textures.remove('local_screen');
          changed();
        }
      }
      Error.throwWithStackTrace(
        error is GroupCallSharingException
            ? error
            : GroupCallSharingException(stage, error),
        stack,
      );
    }
  }

  void _interruptPresentation({bool errorState = false}) {
    if (_stoppingShare != null || (!sharing && !startingShare)) return;
    if (errorState) error = 'screen_connection';
    _presentation?.interrupted = true;
    final epoch = generation;
    unawaited(
      setSharing(null).catchError((Object _) {
        if (current(epoch)) {
          error = 'screen_connection';
          changed();
        }
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background = CallDevicePolicy.current.backgroundFor(state);
    if (background == null || background == _background) return;
    _background = background;
    if (!active || phase == GroupCallPhase.leaving) return;
    _runInBackground(
      _control((epoch) async {
        if (videoEnabled) {
          final paused = _background;
          await engine.command('pauseVideo', {'paused': paused});
          if (!current(epoch)) return;
          await action('toggleGroupCallIsMyVideoPaused', {
            'is_my_video_paused': paused,
          });
        }
        if (current(epoch)) await syncSubscriptions();
      }),
    );
    changed();
  }

  Future<void> _cleanupRemote() async {
    if (groupCallId == 0) return;
    _joinRequested = false;
    try {
      await action('leaveGroupCall').timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<void> leave({bool forRejoin = false}) {
    if (!forRejoin) _allowRejoin = false;
    return _beginLeave();
  }

  Future<void> _beginLeave({bool joinFailed = false}) {
    if (_leaving != null) return _leaving!;
    if (!active && !coordinator.owns(this)) return Future.value();
    // A failed join is itself awaiting this teardown. Never await it back.
    final joining = joinFailed ? null : _joining;
    final creating = _creating;
    final leaveServer =
        _joinRequested ||
        phase == GroupCallPhase.connected ||
        phase == GroupCallPhase.reconnecting;
    phase = GroupCallPhase.leaving;
    _pendingControls = 0;
    ++generation;
    late final Future<void> task;
    task =
        Future<void>(() async {
          Future<void> stopLocal() async {
            // Drain native creation, but don't hold the camera/mic for TDLib RPCs.
            try {
              await creating;
            } catch (_) {}
            await _subscriptionWork.catchError((_) {});
            await engine.stop();
          }

          Future<void> leaveRemote() async {
            try {
              await joining;
            } catch (_) {}
            if (leaveServer) await _cleanupRemote();
          }

          try {
            await Future.wait([stopLocal(), leaveRemote()]);
          } catch (_) {
            // Keep the coordinator lease until a retry confirms native shutdown.
            phase = GroupCallPhase.failed;
            error = 'release_failed';
            rethrow;
          } finally {
            store.reset();
            textures.clear();
            _subscribed.clear();
            _subscriptionWork = Future.value();
            _parts.clear();
            _sharingWork = null;
            _stoppingShare = null;
            _presentation = null;
            _controlWork = Future.value();
            _timeRequestEpoch = null;
            participantId = null;
            inviteHash = '';
            pinned = null;
            sharing = false;
            videoEnabled = false;
            muted = true;
            speaker = false;
            handBusy = false;
            _handRaised = null;
          }
          phase = joinFailed ? GroupCallPhase.failed : GroupCallPhase.ended;
          coordinator.release(this);
        }).whenComplete(() {
          if (identical(_leaving, task)) _leaving = null;
          changed();
        });
    _leaving = task;
    changed();
    return task;
  }

  Future<void> prepareForShutdown() async {
    WidgetsBinding.instance.removeObserver(this);
    final subscriptions = [_tdSub, _mediaSub, _accountSub];
    _tdSub = _mediaSub = _accountSub = null;
    await Future.wait<void>([
      for (final sub in subscriptions)
        if (sub != null) sub.cancel(),
      leave(),
    ]);
  }

  @override
  void dispose() {
    _runInBackground(prepareForShutdown());
    _disposed = true;
    super.dispose();
  }
}
