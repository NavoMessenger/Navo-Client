import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/outgoing_media_files.dart';
import 'package:navo/community_passport/community_badge_actions.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/media/telegram_video_export.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late File original, manifest, restored;
  late Future<TdObject> Function(TdObject) post;
  final td = TdClient.forTesting(
    clients: {1: 11, 2: 22},
    activeSlot: 1,
    query: (request, client) async {
      expect(client, 11);
      switch (request.type) {
        case 'getMe':
          return {'@type': 'user', 'id': 8};
        case 'canPostStory':
          return {'@type': 'canPostStoryResultOk'};
        case 'postStory':
          return post(request);
        default:
          throw StateError('unexpected query');
      }
    },
  );
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('navo-story-recovery-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => directory.path);
    final root = await OutgoingMediaFiles.root();
    original = await File(
      '${directory.path}/library.mp4',
    ).writeAsString('original');
    final dir = await root.createTemp('story-');
    restored = await original.copy('${dir.path}/story.mp4');
    await restored.setLastModified(DateTime.utc(2020));
    manifest = await File('${root.path}/ownership.json').writeAsString(
      jsonEncode({
        'submitted': [restored.path],
        'stories': {
          restored.path: {'slot': 1, 'poster': -90, 'id': 102},
        },
      }),
    );
    await OutgoingMediaFiles.initialize(client: td);
  });

  tearDownAll(() async {
    await OutgoingMediaFiles.flush();
    await directory.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
  });

  Future<void> emit(Map<String, dynamic> update, {int client = 11}) async {
    td.applyUpdateForTesting({'@client_id': client, ...update});
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> released(String path) async {
    expect(OutgoingMediaFiles.owns(path), false);
    for (var i = 0; i < 100 && await File(path).exists(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }
    expect(await File(path).exists(), false);
    expect(await original.readAsString(), 'original');
    await OutgoingMediaFiles.flush();
    final journal = jsonDecode(await manifest.readAsString()) as Map;
    expect(journal['submitted'], isNot(contains(path)));
    expect(journal['stories'], isNot(contains(path)));
  }

  test(
    'old submitted source survives restart until exact poster, slot and temporary id succeed',
    () async {
      const success = {
        '@type': 'updateStoryPostSucceeded',
        'old_story_id': 102,
        'story': {'id': 203, 'poster_chat_id': -90},
      };
      await emit(success, client: 22);
      await emit({...success, 'old_story_id': 101});
      await emit({
        ...success,
        'story': {'poster_chat_id': -91},
      });
      expect(OutgoingMediaFiles.owns(restored.path), true);
      expect(await restored.exists(), true);
      await emit(success);
      await released(restored.path);
    },
  );

  test(
    'each accepted source journals its id and releases on failure or deletion',
    () async {
      final first = await OutgoingMediaFiles.copy(original.path);
      final second = await OutgoingMediaFiles.copy(original.path);
      for (final (path, id) in [(first, 87), (second, 88)]) {
        await OutgoingMediaFiles.handOffStory(path, slot: 1, poster: -90);
        await OutgoingMediaFiles.bindStory(path, id);
        final journal = jsonDecode(await manifest.readAsString()) as Map;
        expect(journal['submitted'], contains(path));
        expect(journal['stories'][path], {'slot': 1, 'poster': -90, 'id': id});
      }
      await emit({
        '@type': 'updateStoryPostFailed',
        'story': {'poster_chat_id': -90, 'id': 87},
      });
      await released(first);
      expect(await File(second).exists(), true);
      await emit({
        '@type': 'updateStoryDeleted',
        'story_poster_chat_id': -90,
        'story_id': 88,
      });
      await released(second);
    },
  );

  test(
    'only matching completed uploads can release a post with an unknown id',
    () async {
      final path = await OutgoingMediaFiles.copy(original.path);
      Map<String, dynamic> upload(bool done) => {
        '@type': 'updateFile',
        'file': {
          '@type': 'file',
          'local': {'path': path},
          'remote': {'is_uploading_completed': done},
        },
      };
      await emit(upload(true));
      await OutgoingMediaFiles.handOffStory(path, slot: 1, poster: -90);
      await emit(upload(false));
      await emit(upload(true), client: 22);
      expect(await File(path).exists(), true);
      await emit(upload(true));
      await released(path);
      await OutgoingMediaFiles.bindStory(path, 129);
      expect(OutgoingMediaFiles.owns(path), false);
    },
  );

  Future<void> publish({bool video = false}) =>
      CommunityBadgeTelegramActions.publishCommunityBadgeStory(
        pngBytes: Uint8List.fromList([42]),
        caption: 'kept',
        privacy: CommunityBadgeStoryPrivacy.contacts,
        slot: 1,
        clientId: 11,
        posterChatId: -90,
        video: video ? TelegramVideo(original, 8, false) : null,
        rememberAudience: false,
        client: td,
      );

  test(
    'publisher handles success before the post reply and definitive refusal',
    () async {
      late String path;
      post = (request) async {
        path = request.obj('content')!.obj('photo')!.str('path')!;
        expect(await File(path).readAsBytes(), [42]);
        final journal = jsonDecode(await manifest.readAsString()) as Map;
        expect(journal['submitted'], contains(path));
        expect(journal['stories'][path], {
          'slot': 1,
          'poster': -90,
          'id': null,
        });
        await emit({
          '@type': 'updateStoryPostSucceeded',
          'old_story_id': 58,
          'story': {'poster_chat_id': -90, 'id': 102},
        });
        return {'@type': 'story', 'id': 58, 'poster_chat_id': -90};
      };
      await publish();
      await released(path);

      post = (request) async {
        path = request.obj('content')!.obj('video')!.str('path')!;
        expect(path, isNot(original.path));
        throw TdError({'code': 400, 'message': 'rejected'});
      };
      await expectLater(publish(video: true), throwsA(isA<TdError>()));
      await released(path);
    },
  );

  test(
    'lost video post reply retains the copy and can recover its id from a later update',
    () async {
      late String path;
      post = (request) async {
        path = request.obj('content')!.obj('video')!.str('path')!;
        throw TimeoutException('response lost');
      };
      await expectLater(
        publish(video: true),
        throwsA(
          isA<CommunityPassportException>().having(
            (e) => e.code,
            'code',
            'story_pending',
          ),
        ),
      );
      expect(await File(path).readAsString(), 'original');
      await emit({
        '@type': 'updateStory',
        'story': {
          'poster_chat_id': -90,
          'id': 56,
          'is_being_posted': true,
          'content': {
            'video': {
              '@type': 'file',
              'local': {'path': path},
            },
          },
        },
      });
      expect(await File(path).exists(), true);
      await emit({
        '@type': 'updateStoryDeleted',
        'story_poster_chat_id': -90,
        'story_id': 56,
      });
      await released(path);
    },
  );

  test(
    'switch during post records temporary ID on the original slot before leaving',
    () async {
      late String path;
      post = (request) async {
        path = request.obj('content')!.obj('video')!.str('path')!;
        td.activateForTesting(2);
        return {'@type': 'story', 'id': 59, 'poster_chat_id': -90};
      };
      addTearDown(() => td.activateForTesting(1));
      await expectLater(
        publish(video: true),
        throwsA(
          isA<CommunityPassportException>().having(
            (e) => e.code,
            'code',
            'account_changed',
          ),
        ),
      );
      const failure = {
        '@type': 'updateStoryPostFailed',
        'story': {'poster_chat_id': -90, 'id': 59},
      };
      await emit(failure, client: 22);
      expect(await File(path).exists(), true);
      await emit(failure);
      await released(path);
    },
  );
  test(
    'journal failure blocks initial post but never reverses an accepted story',
    () async {
      final temp = Directory('${manifest.path}.tmp');
      var submissions = 0;
      late String path;
      post = (request) async {
        submissions++;
        path = request.obj('content')!.obj('photo')!.str('path')!;
        await temp.create();
        await emit({
          '@type': 'updateStoryPostSucceeded',
          'old_story_id': 60,
          'story': {'poster_chat_id': -90, 'id': 103},
        });
        return {'@type': 'story', 'id': 60, 'poster_chat_id': -90};
      };
      await OutgoingMediaFiles.flush();
      try {
        await temp.create();
        await expectLater(publish(), throwsA(isA<FileSystemException>()));
        expect(submissions, 0);
        await OutgoingMediaFiles.flush();
        await temp.delete();
        await publish();
        expect(submissions, 1);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      await released(path);
    },
  );
}
