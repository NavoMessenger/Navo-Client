import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/full_image_viewer.dart';
import 'package:navo/desktop_aux/desktop_aux_window_protocol.dart';
import 'package:navo/miniapp/mini_app_window_protocol.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('desktop auxiliary arguments round-trip with version and owner', () {
    const original = DesktopAuxWindowArgs(
      kind: DesktopAuxWindowKind.media,
      accountSlot: 2,
      clientId: 17,
      generation: 9,
      localeTag: 'zh_CN',
      themeMode: 'dark',
      glassPreset: 'immersive',
    );

    final parsed = DesktopAuxWindowArgs.tryParse(original.encode());

    expect(parsed, isNotNull);
    expect(parsed!.kind, DesktopAuxWindowKind.media);
    expect(parsed.accountSlot, 2);
    expect(parsed.clientId, 17);
    expect(parsed.generation, 9);
    expect(parsed.localeTag, 'zh_CN');
    expect(parsed.themeMode, 'dark');
    expect(parsed.glassPreset, 'immersive');
  });

  test('auxiliary engine density round-trips exactly with legacy fallback', () {
    const args = DesktopAuxWindowArgs(
      kind: DesktopAuxWindowKind.media,
      accountSlot: 0,
      clientId: 10,
      generation: 1,
      localeTag: 'en',
      themeMode: 'dark',
      glassTint: 37,
    );
    final parsed = DesktopAuxWindowArgs.tryParse(args.encode())!;
    expect(parsed.effectiveGlassTint, 37);
    expect(parsed.glassPreset, 'standard');
    final old = jsonDecode(args.encode()) as Map<String, dynamic>;
    old.remove('glassTint');
    old['glassPreset'] = 'immersive';
    expect(
      DesktopAuxWindowArgs.tryParse(jsonEncode(old))!.effectiveGlassTint,
      0,
    );
  });

  test('Mini App density decoding accepts new, invalid and legacy inputs', () {
    final raw = {
      'businessId': 'miniapp',
      'url': 'https://example.com',
      'glassTint': 63,
      'glassPreset': 'immersive',
    };
    expect(MiniAppWindowArgs.tryParse(jsonEncode(raw))!.effectiveGlassTint, 63);
    raw['glassTint'] = 'invalid';
    expect(MiniAppWindowArgs.tryParse(jsonEncode(raw))!.effectiveGlassTint, 0);
    raw.remove('glassTint');
    raw['glassPreset'] = 'powerSave';
    expect(
      MiniAppWindowArgs.tryParse(jsonEncode(raw))!.effectiveGlassTint,
      100,
    );
  });

  test('rejects another business id and protocol version', () {
    expect(
      DesktopAuxWindowArgs.tryParse(
        '{"businessId":"miniapp","version":1,"kind":"media"}',
      ),
      isNull,
    );
    expect(
      DesktopAuxWindowArgs.tryParse(
        '{"businessId":"desktopAux","version":99,"kind":"media"}',
      ),
      isNull,
    );
  });

  test('media request preserves occurrence order and start index', () {
    const request = DesktopMediaOpenRequest(
      startIndex: 1,
      sourceChatId: 42,
      items: [
        DesktopMediaItem(kind: DesktopMediaKind.image, fileId: 10),
        DesktopMediaItem(
          kind: DesktopMediaKind.video,
          fileId: 11,
          thumbnailFileId: 12,
          miniThumbnailBase64: 'AQID',
          thumbnailLocalPath: '/tmp/thumb.jpg',
          looping: true,
          muted: true,
          messageId: 99,
          forwardMessageIds: [98, 99, 100],
          sourceChatId: 42,
          stickerSetId: 77,
          stickerSetTitle: 'Animals',
          stickerSetInstalled: true,
        ),
      ],
    );

    final json = request.toJson(generation: 7);
    final items = (json['items']! as List)
        .cast<Map<dynamic, dynamic>>()
        .map(DesktopMediaItem.fromJson)
        .toList();

    expect(json['generation'], 7);
    expect(json['startIndex'], 1);
    expect(json['sourceChatId'], 42);
    expect(items.map((item) => item.fileId), [10, 11]);
    expect(items.last.looping, isTrue);
    expect(items.last.muted, isTrue);
    expect(items.last.miniThumbnailBase64, 'AQID');
    expect(items.last.thumbnailLocalPath, '/tmp/thumb.jpg');
    expect(items.last.messageId, 99);
    expect(items.last.effectiveForwardMessageIds, [98, 99, 100]);
    expect(items.last.sourceChatId, 42);
    expect(items.last.canOpenOriginal, isTrue);
    expect(items.last.canForward, isTrue);
    expect(items.last.stickerSetId, 77);
    expect(items.last.stickerSetTitle, 'Animals');
    expect(items.last.stickerSetInstalled, isTrue);
    expect(items.last.canOpenStickerSet, isTrue);
  });

  test('media item keeps optional progressive thumbnail fields compatible', () {
    const item = DesktopMediaItem(
      kind: DesktopMediaKind.image,
      fileId: 90,
      thumbnailFileId: 80,
      miniThumbnailBase64: 'BAUG',
      thumbnailLocalPath: '/cache/80.jpg',
    );

    final decoded = DesktopMediaItem.fromJson(item.toJson());
    expect(decoded.fileId, 90);
    expect(decoded.thumbnailFileId, 80);
    expect(decoded.miniThumbnailBase64, 'BAUG');
    expect(decoded.thumbnailLocalPath, '/cache/80.jpg');

    final legacy = DesktopMediaItem.fromJson({'kind': 'image', 'fileId': 91});
    expect(legacy.fileId, 91);
    expect(legacy.thumbnailFileId, isNull);
    expect(legacy.miniThumbnailBase64, isNull);
    expect(legacy.thumbnailLocalPath, isNull);
  });

  test(
    'desktop image viewer sends the real thumbnail and mini placeholder',
    () {
      final viewer = FullImageViewer(
        items: [
          TdFileRef(
            id: 90,
            miniThumb: Uint8List.fromList([1, 2, 3]),
            thumbnail: TdFileRef(id: 80),
          ),
        ],
      );

      final item = viewer.desktopMediaRequest().items.single;
      expect(item.fileId, 90);
      expect(item.thumbnailFileId, 80);
      expect(item.miniThumbnailBase64, 'AQID');
    },
  );

  test('desktop viewer keeps a playable video without a cover', () {
    final message = ChatMessage(
      id: 7,
      chatId: 42,
      isOutgoing: false,
      text: '',
      date: 1,
      contentType: 'messageVideo',
      video: TdFileRef(id: 700),
    );
    final sequence = MediaViewerSequence.fromMessages([
      message,
    ], selected: message);
    final viewer = FullImageViewer(
      items: sequence.items,
      videos: sequence.videos,
      animations: sequence.animations,
      messages: sequence.messages,
    );

    final item = viewer.desktopMediaRequest().items.single;
    expect(item.kind, DesktopMediaKind.video);
    expect(item.fileId, 700);
    expect(item.thumbnailFileId, isNull);

    final decoded = DesktopMediaItem.fromJson(item.toJson());
    expect(decoded.fileId, 700);
    expect(decoded.thumbnailFileId, isNull);
  });

  test('call snapshot is serializable without a second CallManager', () {
    const snapshot = CallWindowSnapshot(
      generation: 8,
      revision: 12,
      callId: 5,
      peerUserId: 44,
      peerName: 'Alice',
      phase: 'active',
      isVideo: true,
      isMuted: false,
      isVideoEnabled: true,
      isScreenSharing: false,
      isIncoming: false,
      peerPhotoFileId: 19,
      emojis: ['🔑', '🦊', '🌙', '🎈'],
      startedAtMilliseconds: 123456,
      useFrontCamera: false,
    );

    final withThumb = CallWindowSnapshot(
      generation: snapshot.generation,
      revision: snapshot.revision,
      callId: snapshot.callId,
      peerUserId: snapshot.peerUserId,
      peerName: snapshot.peerName,
      phase: snapshot.phase,
      isVideo: snapshot.isVideo,
      isMuted: snapshot.isMuted,
      isVideoEnabled: snapshot.isVideoEnabled,
      isScreenSharing: snapshot.isScreenSharing,
      isIncoming: snapshot.isIncoming,
      peerPhotoFileId: snapshot.peerPhotoFileId,
      peerPhotoMiniThumb: Uint8List.fromList([1, 2, 3, 255]),
      emojis: snapshot.emojis,
      startedAtMilliseconds: snapshot.startedAtMilliseconds,
      useFrontCamera: snapshot.useFrontCamera,
    );

    final decoded = CallWindowSnapshot.fromJson(withThumb.toJson());

    expect(decoded.generation, 8);
    expect(decoded.revision, 12);
    expect(decoded.callId, 5);
    expect(decoded.peerUserId, 44);
    expect(decoded.peerName, 'Alice');
    expect(decoded.phase, 'active');
    expect(decoded.isVideoEnabled, isTrue);
    expect(decoded.peerPhotoFileId, 19);
    expect(decoded.peerPhotoMiniThumb, [1, 2, 3, 255]);
    expect(decoded.emojis, ['🔑', '🦊', '🌙', '🎈']);
    expect(decoded.startedAtMilliseconds, 123456);
    expect(decoded.useFrontCamera, isFalse);
  });

  test(
    'group window snapshot carries role and endpoint state without texture IDs',
    () {
      const snapshot = CallWindowSnapshot(
        generation: 12,
        revision: 4,
        callId: 91,
        peerUserId: -100123,
        peerName: 'Channel',
        phase: 'connected',
        isVideo: true,
        isMuted: true,
        isVideoEnabled: false,
        isScreenSharing: false,
        isIncoming: false,
        group: {
          'session': 7,
          'channel': true,
          'rtmp': true,
          'canManage': false,
          'canSpeak': false,
          'participants': [
            {'key': 'messageSenderUser:1', 'name': 'Viewer'},
          ],
          'videos': [
            {'endpoint': 'unified', 'width': 1280, 'height': 720},
          ],
        },
      );
      final decoded = CallWindowSnapshot.fromJson(snapshot.toJson());
      expect(decoded.generation, 12);
      expect(decoded.callId, 91);
      expect(decoded.group?['rtmp'], isTrue);
      expect(decoded.group?['canSpeak'], isFalse);
      expect((decoded.group?['videos'] as List).single['endpoint'], 'unified');
      expect(snapshot.toJson().toString(), isNot(contains('textureId')));
    },
  );

  test('participant command preserves the complete MessageSender identity', () {
    final parsed = GroupParticipantWindowCommand.tryParse(
      'participant:mute:messageSenderChat:123',
    );
    expect(parsed?.operation, 'mute');
    expect(parsed?.participantKey, 'messageSenderChat:123');
    expect(GroupParticipantWindowCommand.tryParse('participant:end:1'), isNull);
  });

  test('story ids are not treated as chat message actions', () {
    const story = DesktopMediaItem(
      kind: DesktopMediaKind.story,
      fileId: 1,
      sourceChatId: 42,
      messageId: 7,
    );

    expect(story.canOpenOriginal, isFalse);
    expect(story.canForward, isFalse);
  });

  test('single media forwarding falls back to its message id', () {
    const media = DesktopMediaItem(
      kind: DesktopMediaKind.image,
      fileId: 1,
      sourceChatId: 42,
      messageId: 7,
    );

    expect(media.canForward, isTrue);
    expect(media.effectiveForwardMessageIds, [7]);
  });

  test('media handoff preserves page and playback state', () {
    const resume = DesktopMediaResumeState(
      index: 3,
      positionMilliseconds: 12500,
      wasPlaying: false,
      volume: 0.4,
      speed: 1.5,
    );
    const request = DesktopMediaOpenRequest(
      items: [DesktopMediaItem(kind: DesktopMediaKind.video, fileId: 1)],
    );

    final json = request.toJson(
      generation: 8,
      resumeState: resume,
      startIndexOverride: resume.index,
    );
    final decoded = DesktopMediaResumeState.tryParse(json['resumeState']);

    expect(json['startIndex'], 3);
    expect(decoded?.index, 3);
    expect(decoded?.positionMilliseconds, 12500);
    expect(decoded?.wasPlaying, isFalse);
    expect(decoded?.volume, 0.4);
    expect(decoded?.speed, 1.5);
  });

  test('call command carries window and call ownership fences', () {
    const command = CallWindowCommand(
      command: 'setMuted:true',
      windowGeneration: 4,
      callGeneration: 8,
      callId: 55,
      snapshotRevision: 12,
      requestId: 3,
    );

    final decoded = CallWindowCommand.tryParse(command.toJson());

    expect(decoded, isNotNull);
    expect(decoded!.command, 'setMuted:true');
    expect(decoded.windowGeneration, 4);
    expect(decoded.callGeneration, 8);
    expect(decoded.callId, 55);
    expect(decoded.snapshotRevision, 12);
    expect(decoded.requestId, 3);
    expect(CallWindowCommand.tryParse({'command': 'end'}), isNull);
  });

  test('v6 resource snapshot round-trips without content identifiers', () {
    const snapshot = DesktopAuxResourceSnapshot(
      generation: 7,
      players: 1,
      disposingPlayers: 2,
      quarantinedPlayers: 3,
      textures: 1,
      imageCacheItems: 4,
      imageCacheBytes: 1024,
      pendingReleases: 2,
      nativeWorkerCount: 1,
      pendingNativeDeletes: 2,
      callProjections: 1,
    );

    final json = snapshot.toJson();
    final decoded = DesktopAuxResourceSnapshot.fromJson(json);

    expect(kDesktopAuxProtocolVersion, 6);
    expect(decoded.generation, 7);
    expect(decoded.quarantinedPlayers, 3);
    expect(decoded.imageCacheBytes, 1024);
    expect(decoded.callProjections, 1);
    expect(decoded.nativeWorkerCount, 1);
    expect(decoded.pendingNativeDeletes, 2);
    expect(decoded.hasHeavyMediaResources, isTrue);
    expect(decoded.hasEngineScopedResources, isTrue);
    expect(json.keys, isNot(contains('fileId')));
    expect(json.keys, isNot(contains('chatId')));
  });

  test('empty released snapshot satisfies the heavy-resource barrier', () {
    const snapshot = DesktopAuxResourceSnapshot(generation: 9);
    expect(snapshot.hasHeavyMediaResources, isFalse);
  });

  test('idle worker blocks engine shutdown but not media replacement', () {
    const snapshot = DesktopAuxResourceSnapshot(
      generation: 9,
      nativeWorkerCount: 1,
    );
    expect(snapshot.hasHeavyMediaResources, isFalse);
    expect(snapshot.hasEngineScopedResources, isTrue);
  });

  test('call projection blocks child engine removal until detached', () {
    const snapshot = DesktopAuxResourceSnapshot(
      generation: 9,
      callProjections: 1,
    );
    expect(snapshot.hasHeavyMediaResources, isFalse);
    expect(snapshot.hasEngineScopedResources, isTrue);
  });

  test('decoded image cache is part of the heavy-resource barrier', () {
    const snapshot = DesktopAuxResourceSnapshot(
      generation: 9,
      imageCacheItems: 1,
      imageCacheBytes: 16 << 20,
    );
    expect(snapshot.hasHeavyMediaResources, isTrue);
  });

  test(
    'media activation gate never overlaps release and next install',
    () async {
      final gate = DesktopAuxSerialResourceGate();
      final releaseBarrier = Completer<void>();
      final events = <String>[];

      final transition = gate.transition(
        releasePrevious: () async {
          events.add('release:start');
          await releaseBarrier.future;
          events.add('release:end');
        },
        canActivate: () => true,
        activate: () async => events.add('activate'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, ['release:start']);
      releaseBarrier.complete();
      await transition;
      expect(events, ['release:start', 'release:end', 'activate']);
    },
  );

  test('forward target projection round-trips without message content', () {
    const target = DesktopForwardTarget(
      chatId: 42,
      title: 'Team',
      subtitle: 'Group',
      kind: DesktopForwardTargetKind.group,
      photoFileId: 7,
      miniThumbnailBase64: 'AQID',
    );

    final json = target.toJson();
    final decoded = DesktopForwardTarget.tryParse(json);

    expect(decoded?.chatId, 42);
    expect(decoded?.title, 'Team');
    expect(decoded?.kind, DesktopForwardTargetKind.group);
    expect(decoded?.usesSquareAvatar, isTrue);
    expect(json.keys, isNot(contains('messageId')));
    expect(DesktopForwardTarget.tryParse({'chatId': 0}), isNull);
  });
  test(
    'window protocols carry rendering mode and accept older launch arguments',
    () {
      for (final mode in ['auto', 'effects', 'powerSave']) {
        final args = DesktopAuxWindowArgs(
          kind: DesktopAuxWindowKind.media,
          accountSlot: 0,
          clientId: 10,
          generation: 1,
          localeTag: 'en',
          themeMode: 'dark',
          glassPerformanceMode: mode,
        );
        expect(
          DesktopAuxWindowArgs.tryParse(args.encode())!.glassPerformanceMode,
          mode,
        );
        final old = jsonDecode(args.encode()) as Map<String, dynamic>;
        old.remove('glassPerformanceMode');
        expect(
          DesktopAuxWindowArgs.tryParse(jsonEncode(old))!.glassPerformanceMode,
          'auto',
        );
        final mini = {
          'businessId': 'miniapp',
          'url': 'https://example.com',
          'glassPerformanceMode': mode,
        };
        final parsed = MiniAppWindowArgs.tryParse(jsonEncode(mini))!;
        expect(
          MiniAppWindowArgs.tryParse(parsed.encode())!.glassPerformanceMode,
          mode,
        );
        mini.remove('glassPerformanceMode');
        expect(
          MiniAppWindowArgs.tryParse(jsonEncode(mini))!.glassPerformanceMode,
          'auto',
        );
      }
    },
  );
}
