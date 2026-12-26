import '../theme/app_theme.dart';
import 'dart:convert';
import 'dart:typed_data';
import '../theme/glass_profile.dart';

const int kDesktopAuxProtocolVersion = 6;
const String kDesktopAuxBusinessId = 'desktopAux';
const String kDesktopAuxHostChannel = 'navo/desktop_aux_host';

enum DesktopAuxWindowKind { media, call }

/// Serializes destructive release/install transitions. A new media page may
/// not allocate a decoder or texture until the previous page's release future
/// has completed.
class DesktopAuxSerialResourceGate {
  Future<void> _tail = Future<void>.value();

  Future<void> transition({
    required Future<void> Function() releasePrevious,
    required bool Function() canActivate,
    required Future<void> Function() activate,
  }) {
    final task = _tail.catchError((_) {}).then<void>((_) async {
      if (!canActivate()) return;
      await releasePrevious();
      if (!canActivate()) return;
      await activate();
    });
    _tail = task;
    return task;
  }

  Future<void> drain() => _tail.catchError((_) {});
}

/// Privacy-safe resource accounting exchanged between the child engine and
/// the main engine. It deliberately contains no file, chat, or user IDs.
class DesktopAuxResourceSnapshot {
  const DesktopAuxResourceSnapshot({
    required this.generation,
    this.players = 0,
    this.disposingPlayers = 0,
    this.quarantinedPlayers = 0,
    this.textures = 0,
    this.streams = 0,
    this.lottieLeases = 0,
    this.imageCacheItems = 0,
    this.imageCacheBytes = 0,
    this.pendingReleases = 0,
    this.nativeWorkerCount = 0,
    this.pendingNativeDeletes = 0,
    this.callProjections = 0,
  });

  final int generation;
  final int players;
  final int disposingPlayers;
  final int quarantinedPlayers;
  final int textures;
  final int streams;
  final int lottieLeases;
  final int imageCacheItems;
  final int imageCacheBytes;
  final int pendingReleases;
  final int nativeWorkerCount;
  final int pendingNativeDeletes;
  final int callProjections;

  bool get hasHeavyMediaResources =>
      players != 0 ||
      disposingPlayers != 0 ||
      quarantinedPlayers != 0 ||
      textures != 0 ||
      streams != 0 ||
      lottieLeases != 0 ||
      imageCacheItems != 0 ||
      imageCacheBytes != 0 ||
      pendingReleases != 0;

  bool get hasEngineScopedResources =>
      hasHeavyMediaResources ||
      nativeWorkerCount != 0 ||
      pendingNativeDeletes != 0 ||
      callProjections != 0;

  Map<String, dynamic> toJson() => {
    'generation': generation,
    'players': players,
    'disposingPlayers': disposingPlayers,
    'quarantinedPlayers': quarantinedPlayers,
    'textures': textures,
    'streams': streams,
    'lottieLeases': lottieLeases,
    'imageCacheItems': imageCacheItems,
    'imageCacheBytes': imageCacheBytes,
    'pendingReleases': pendingReleases,
    'nativeWorkerCount': nativeWorkerCount,
    'pendingNativeDeletes': pendingNativeDeletes,
    'callProjections': callProjections,
  };

  static DesktopAuxResourceSnapshot fromJson(Map<dynamic, dynamic> json) =>
      DesktopAuxResourceSnapshot(
        generation: (json['generation'] as num?)?.toInt() ?? -1,
        players: (json['players'] as num?)?.toInt() ?? 0,
        disposingPlayers: (json['disposingPlayers'] as num?)?.toInt() ?? 0,
        quarantinedPlayers: (json['quarantinedPlayers'] as num?)?.toInt() ?? 0,
        textures: (json['textures'] as num?)?.toInt() ?? 0,
        streams: (json['streams'] as num?)?.toInt() ?? 0,
        lottieLeases: (json['lottieLeases'] as num?)?.toInt() ?? 0,
        imageCacheItems: (json['imageCacheItems'] as num?)?.toInt() ?? 0,
        imageCacheBytes: (json['imageCacheBytes'] as num?)?.toInt() ?? 0,
        pendingReleases: (json['pendingReleases'] as num?)?.toInt() ?? 0,
        nativeWorkerCount: (json['nativeWorkerCount'] as num?)?.toInt() ?? 0,
        pendingNativeDeletes:
            (json['pendingNativeDeletes'] as num?)?.toInt() ?? 0,
        callProjections: (json['callProjections'] as num?)?.toInt() ?? 0,
      );
}

class DesktopAuxWindowArgs {
  const DesktopAuxWindowArgs({
    required this.kind,
    required this.accountSlot,
    required this.clientId,
    required this.generation,
    required this.localeTag,
    required this.themeMode,
    this.glassPreset = 'standard',
    this.glassTint,
    this.glassPerformanceMode = 'auto',
    this.brandColor = 0xFF000000 | AppTheme.defaultBrand,
  });

  final DesktopAuxWindowKind kind;
  final int accountSlot;
  final int clientId;
  final int generation;
  final String localeTag;
  final String themeMode;
  final String glassPreset;
  final int? glassTint;
  final String glassPerformanceMode;
  final int brandColor;
  int get effectiveGlassTint =>
      decodeGlassTint(tint: glassTint, preset: glassPreset);

  String encode() => jsonEncode({
    'businessId': kDesktopAuxBusinessId,
    'version': kDesktopAuxProtocolVersion,
    'kind': kind.name,
    'accountSlot': accountSlot,
    'clientId': clientId,
    'generation': generation,
    'localeTag': localeTag,
    'themeMode': themeMode,
    'glassPreset': legacyGlassPresetForTint(effectiveGlassTint).name,
    'glassTint': effectiveGlassTint,
    'glassPerformanceMode': glassPerformanceMode,
    'brandColor': brandColor,
  });

  static DesktopAuxWindowArgs? tryParse(String raw) {
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final json = Map<String, dynamic>.from(decoded);
      if (json['businessId'] != kDesktopAuxBusinessId ||
          json['version'] != kDesktopAuxProtocolVersion) {
        return null;
      }
      final kind = DesktopAuxWindowKind.values.where(
        (value) => value.name == json['kind'],
      );
      if (kind.isEmpty) return null;
      return DesktopAuxWindowArgs(
        kind: kind.first,
        accountSlot: (json['accountSlot'] as num?)?.toInt() ?? -1,
        clientId: (json['clientId'] as num?)?.toInt() ?? -1,
        generation: (json['generation'] as num?)?.toInt() ?? -1,
        localeTag: json['localeTag']?.toString() ?? 'en',
        themeMode: json['themeMode']?.toString() ?? 'system',
        glassPreset: json['glassPreset']?.toString() ?? 'standard',
        glassPerformanceMode:
            json['glassPerformanceMode']?.toString() ?? 'auto',
        brandColor: decodeThemeAccent(json['brandColor']),
        glassTint: decodeGlassTint(
          tint: json['glassTint'],
          preset: json['glassPreset'],
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

String desktopAuxPeerChannel(String windowId) =>
    'navo/desktop_aux_peer/$windowId';

enum DesktopMediaKind { image, video, story, storyImage, sticker }

enum DesktopForwardTargetKind { saved, privateChat, group, channel, bot }

/// Lightweight chat projection supplied by the main engine to a media child.
/// The child never initializes TDLib and receives no message contents.
class DesktopForwardTarget {
  const DesktopForwardTarget({
    required this.chatId,
    required this.title,
    required this.kind,
    this.subtitle = '',
    this.photoFileId,
    this.miniThumbnailBase64,
  });

  final int chatId;
  final String title;
  final String subtitle;
  final DesktopForwardTargetKind kind;
  final int? photoFileId;
  final String? miniThumbnailBase64;

  bool get isSaved => kind == DesktopForwardTargetKind.saved;
  bool get usesSquareAvatar =>
      kind == DesktopForwardTargetKind.group ||
      kind == DesktopForwardTargetKind.channel;

  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'title': title,
    'subtitle': subtitle,
    'kind': kind.name,
    'photoFileId': photoFileId,
    'miniThumbnailBase64': miniThumbnailBase64,
  };

  static DesktopForwardTarget? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final chatId = (raw['chatId'] as num?)?.toInt() ?? 0;
    final title = raw['title']?.toString() ?? '';
    final kindName = raw['kind']?.toString();
    if (chatId == 0 || title.isEmpty || kindName == null) return null;
    final kinds = DesktopForwardTargetKind.values.where(
      (value) => value.name == kindName,
    );
    if (kinds.isEmpty) return null;
    return DesktopForwardTarget(
      chatId: chatId,
      title: title,
      subtitle: raw['subtitle']?.toString() ?? '',
      kind: kinds.first,
      photoFileId: (raw['photoFileId'] as num?)?.toInt(),
      miniThumbnailBase64: raw['miniThumbnailBase64']?.toString(),
    );
  }
}

class DesktopMediaItem {
  const DesktopMediaItem({
    required this.kind,
    required this.fileId,
    this.thumbnailFileId,
    this.miniThumbnailBase64,
    this.thumbnailLocalPath,
    this.title = '',
    this.width,
    this.height,
    this.looping = false,
    this.muted = false,
    this.durationSeconds = 0,
    this.messageId,
    this.canSave = true,
    this.forwardMessageIds = const [],
    this.sourceChatId,
    this.stickerSetId,
    this.stickerSetTitle = '',
    this.stickerSetInstalled = false,
  });

  final DesktopMediaKind kind;
  final int fileId;
  final int? thumbnailFileId;
  final String? miniThumbnailBase64;
  final String? thumbnailLocalPath;
  final String title;
  final int? width;
  final int? height;
  final bool looping;
  final bool muted;
  final int durationSeconds;
  final int? messageId;
  final bool canSave;
  final List<int> forwardMessageIds;
  final int? sourceChatId;
  final int? stickerSetId;
  final String stickerSetTitle;
  final bool stickerSetInstalled;

  bool get canOpenOriginal =>
      kind != DesktopMediaKind.story &&
      kind != DesktopMediaKind.storyImage &&
      (sourceChatId ?? 0) != 0 &&
      (messageId ?? 0) != 0;
  List<int> get effectiveForwardMessageIds => forwardMessageIds.isNotEmpty
      ? forwardMessageIds
      : [if ((messageId ?? 0) != 0) messageId!];
  bool get canForward =>
      kind != DesktopMediaKind.story &&
      kind != DesktopMediaKind.storyImage &&
      (sourceChatId ?? 0) != 0 &&
      effectiveForwardMessageIds.isNotEmpty;
  bool get canOpenStickerSet => (stickerSetId ?? 0) != 0;

  DesktopMediaItem copyWith({
    String? stickerSetTitle,
    bool? stickerSetInstalled,
    List<int>? forwardMessageIds,
  }) => DesktopMediaItem(
    kind: kind,
    fileId: fileId,
    thumbnailFileId: thumbnailFileId,
    miniThumbnailBase64: miniThumbnailBase64,
    thumbnailLocalPath: thumbnailLocalPath,
    title: title,
    width: width,
    height: height,
    looping: looping,
    muted: muted,
    durationSeconds: durationSeconds,
    messageId: messageId,
    canSave: canSave,
    forwardMessageIds: forwardMessageIds ?? this.forwardMessageIds,
    sourceChatId: sourceChatId,
    stickerSetId: stickerSetId,
    stickerSetTitle: stickerSetTitle ?? this.stickerSetTitle,
    stickerSetInstalled: stickerSetInstalled ?? this.stickerSetInstalled,
  );

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'fileId': fileId,
    'thumbnailFileId': thumbnailFileId,
    'miniThumbnailBase64': miniThumbnailBase64,
    'thumbnailLocalPath': thumbnailLocalPath,
    'title': title,
    'width': width,
    'height': height,
    'looping': looping,
    'muted': muted,
    'durationSeconds': durationSeconds,
    'messageId': messageId,
    if (!canSave) 'canSave': false,
    'forwardMessageIds': forwardMessageIds,
    'sourceChatId': sourceChatId,
    'stickerSetId': stickerSetId,
    'stickerSetTitle': stickerSetTitle,
    'stickerSetInstalled': stickerSetInstalled,
  };

  static DesktopMediaItem fromJson(Map<dynamic, dynamic> json) {
    final name = json['kind']?.toString();
    return DesktopMediaItem(
      kind: DesktopMediaKind.values.firstWhere(
        (value) => value.name == name,
        orElse: () => DesktopMediaKind.image,
      ),
      fileId: (json['fileId'] as num?)?.toInt() ?? 0,
      thumbnailFileId: (json['thumbnailFileId'] as num?)?.toInt(),
      miniThumbnailBase64: json['miniThumbnailBase64']?.toString(),
      thumbnailLocalPath: json['thumbnailLocalPath']?.toString(),
      title: json['title']?.toString() ?? '',
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      looping: json['looping'] == true,
      muted: json['muted'] == true,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      messageId: (json['messageId'] as num?)?.toInt(),
      canSave: json['canSave'] != false,
      forwardMessageIds: (json['forwardMessageIds'] as List? ?? const [])
          .whereType<num>()
          .map((value) => value.toInt())
          .where((value) => value != 0)
          .toList(growable: false),
      sourceChatId: (json['sourceChatId'] as num?)?.toInt(),
      stickerSetId: (json['stickerSetId'] as num?)?.toInt(),
      stickerSetTitle: json['stickerSetTitle']?.toString() ?? '',
      stickerSetInstalled: json['stickerSetInstalled'] == true,
    );
  }
}

class DesktopMediaOpenRequest {
  const DesktopMediaOpenRequest({
    required this.items,
    this.startIndex = 0,
    this.title = '',
    this.sourceChatId,
  });

  final List<DesktopMediaItem> items;
  final int startIndex;
  final String title;
  final int? sourceChatId;

  Map<String, dynamic> toJson({
    required int generation,
    DesktopMediaResumeState? resumeState,
    int? startIndexOverride,
  }) => {
    'generation': generation,
    'items': items.map((item) => item.toJson()).toList(growable: false),
    'startIndex': startIndexOverride ?? startIndex,
    'title': title,
    'sourceChatId': sourceChatId,
    if (resumeState != null) 'resumeState': resumeState.toJson(),
  };
}

/// Content-free playback state used while a child media window hands focus to
/// a main-window interaction such as choosing a forward destination.
class DesktopMediaResumeState {
  const DesktopMediaResumeState({
    required this.index,
    required this.positionMilliseconds,
    required this.wasPlaying,
    required this.volume,
    required this.speed,
  });

  final int index;
  final int positionMilliseconds;
  final bool wasPlaying;
  final double volume;
  final double speed;

  Map<String, dynamic> toJson() => {
    'index': index,
    'positionMilliseconds': positionMilliseconds,
    'wasPlaying': wasPlaying,
    'volume': volume,
    'speed': speed,
  };

  static DesktopMediaResumeState? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final index = (raw['index'] as num?)?.toInt() ?? -1;
    if (index < 0) return null;
    return DesktopMediaResumeState(
      index: index,
      positionMilliseconds:
          ((raw['positionMilliseconds'] as num?)?.toInt() ?? 0).clamp(
            0,
            86400000,
          ),
      wasPlaying: raw['wasPlaying'] == true,
      volume: ((raw['volume'] as num?)?.toDouble() ?? 1).clamp(0.0, 1.0),
      speed: ((raw['speed'] as num?)?.toDouble() ?? 1).clamp(0.25, 4.0),
    );
  }
}

/// Implemented by full-screen media widgets that can be represented in the
/// desktop singleton media window without mounting them in the main Navigator.
abstract interface class DesktopAuxMediaLaunchable {
  DesktopMediaOpenRequest desktopMediaRequest();
}

class CallWindowSnapshot {
  const CallWindowSnapshot({
    required this.generation,
    this.revision = 0,
    required this.callId,
    required this.peerUserId,
    required this.peerName,
    required this.phase,
    required this.isVideo,
    required this.isMuted,
    required this.isVideoEnabled,
    required this.isScreenSharing,
    required this.isIncoming,
    this.remoteVideoWidth = 0,
    this.remoteVideoHeight = 0,
    this.localVideoWidth = 0,
    this.localVideoHeight = 0,
    this.peerPhotoFileId,
    this.peerPhotoMiniThumb,
    this.mediaError,
    this.emojis = const [],
    this.startedAtMilliseconds,
    this.useFrontCamera = true,
    this.group,
  });

  final int generation;

  /// Monotonic state revision inside one call generation. It prevents an older
  /// asynchronous IPC delivery from repainting controls with stale state.
  final int revision;
  final int callId;
  final int peerUserId;
  final String peerName;
  final String phase;
  final bool isVideo;
  final bool isMuted;
  final bool isVideoEnabled;
  final bool isScreenSharing;
  final bool isIncoming;
  final int remoteVideoWidth;
  final int remoteVideoHeight;
  final int localVideoWidth;
  final int localVideoHeight;
  final int? peerPhotoFileId;
  final Uint8List? peerPhotoMiniThumb;
  final String? mediaError;
  final List<String> emojis;
  final int? startedAtMilliseconds;
  final bool useFrontCamera;

  /// Presentation-only group/channel state. Media and TDLib stay in the main engine.
  final Map<String, dynamic>? group;

  Map<String, dynamic> toJson() => {
    'generation': generation,
    'revision': revision,
    'callId': callId,
    'peerUserId': peerUserId,
    'peerName': peerName,
    'phase': phase,
    'isVideo': isVideo,
    'isMuted': isMuted,
    'isVideoEnabled': isVideoEnabled,
    'isScreenSharing': isScreenSharing,
    'isIncoming': isIncoming,
    'remoteVideoWidth': remoteVideoWidth,
    'remoteVideoHeight': remoteVideoHeight,
    'localVideoWidth': localVideoWidth,
    'localVideoHeight': localVideoHeight,
    'peerPhotoFileId': peerPhotoFileId,
    'peerPhotoMiniThumb': peerPhotoMiniThumb == null
        ? null
        : base64Encode(peerPhotoMiniThumb!),
    'mediaError': mediaError,
    'emojis': emojis,
    'startedAtMilliseconds': startedAtMilliseconds,
    'useFrontCamera': useFrontCamera,
    if (group != null) 'group': group,
  };

  static CallWindowSnapshot fromJson(Map<dynamic, dynamic> json) {
    Uint8List? miniThumb;
    final encodedThumb = json['peerPhotoMiniThumb']?.toString();
    if (encodedThumb != null && encodedThumb.isNotEmpty) {
      try {
        miniThumb = base64Decode(encodedThumb);
      } catch (_) {}
    }
    return CallWindowSnapshot(
      generation: (json['generation'] as num?)?.toInt() ?? -1,
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      callId: (json['callId'] as num?)?.toInt() ?? 0,
      peerUserId: (json['peerUserId'] as num?)?.toInt() ?? 0,
      peerName: json['peerName']?.toString() ?? '',
      phase: json['phase']?.toString() ?? '',
      isVideo: json['isVideo'] == true,
      isMuted: json['isMuted'] == true,
      isVideoEnabled: json['isVideoEnabled'] == true,
      isScreenSharing: json['isScreenSharing'] == true,
      isIncoming: json['isIncoming'] == true,
      remoteVideoWidth: (json['remoteVideoWidth'] as num?)?.toInt() ?? 0,
      remoteVideoHeight: (json['remoteVideoHeight'] as num?)?.toInt() ?? 0,
      localVideoWidth: (json['localVideoWidth'] as num?)?.toInt() ?? 0,
      localVideoHeight: (json['localVideoHeight'] as num?)?.toInt() ?? 0,
      peerPhotoFileId: (json['peerPhotoFileId'] as num?)?.toInt(),
      peerPhotoMiniThumb: miniThumb,
      mediaError: json['mediaError']?.toString(),
      emojis: (json['emojis'] as List? ?? const [])
          .map((value) => value.toString())
          .toList(growable: false),
      startedAtMilliseconds: (json['startedAtMilliseconds'] as num?)?.toInt(),
      useFrontCamera: json['useFrontCamera'] != false,
      group: json['group'] is Map
          ? Map<String, dynamic>.from(json['group'] as Map)
          : null,
    );
  }
}

class CallWindowCommand {
  const CallWindowCommand({
    required this.command,
    required this.windowGeneration,
    required this.callGeneration,
    required this.callId,
    required this.snapshotRevision,
    required this.requestId,
  });

  final String command;
  final int windowGeneration;
  final int callGeneration;
  final int callId;
  final int snapshotRevision;
  final int requestId;

  Map<String, dynamic> toJson() => {
    'command': command,
    'windowGeneration': windowGeneration,
    'callGeneration': callGeneration,
    'callId': callId,
    'snapshotRevision': snapshotRevision,
    'requestId': requestId,
  };

  static CallWindowCommand? tryParse(Map<dynamic, dynamic> json) {
    final command = json['command']?.toString() ?? '';
    final windowGeneration = (json['windowGeneration'] as num?)?.toInt() ?? -1;
    final callGeneration = (json['callGeneration'] as num?)?.toInt() ?? -1;
    final callId = (json['callId'] as num?)?.toInt() ?? 0;
    final snapshotRevision = (json['snapshotRevision'] as num?)?.toInt() ?? -1;
    final requestId = (json['requestId'] as num?)?.toInt() ?? -1;
    if (command.isEmpty ||
        windowGeneration < 0 ||
        callGeneration < 0 ||
        callId < 0 ||
        snapshotRevision < 0 ||
        requestId < 0) {
      return null;
    }
    return CallWindowCommand(
      command: command,
      windowGeneration: windowGeneration,
      callGeneration: callGeneration,
      callId: callId,
      snapshotRevision: snapshotRevision,
      requestId: requestId,
    );
  }
}

/// Parses a participant command without splitting the MessageSender key,
/// which itself contains a colon (for example messageSenderUser:42).
class GroupParticipantWindowCommand {
  const GroupParticipantWindowCommand(this.operation, this.participantKey);

  final String operation;
  final String participantKey;

  static GroupParticipantWindowCommand? tryParse(String command) {
    const prefix = 'participant:';
    if (!command.startsWith(prefix)) return null;
    final separator = command.indexOf(':', prefix.length);
    if (separator < 0) return null;
    final operation = command.substring(prefix.length, separator);
    final key = command.substring(separator + 1);
    if ((operation != 'mute' && operation != 'unmute') || key.isEmpty) {
      return null;
    }
    return GroupParticipantWindowCommand(operation, key);
  }
}
