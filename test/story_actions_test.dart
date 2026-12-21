import 'package:flutter_test/flutter_test.dart';
import 'package:navo/moments/story_actions.dart';
import 'package:navo/notifications/notification_quick_action.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  const user = <String, dynamic>{
    '@type': 'chat',
    'id': 24,
    'type': {'@type': 'chatTypePrivate', 'user_id': 24},
  };
  const reference = {'story_poster_chat_id': 24, 'story_id': 81};
  late List<TdObject> sent;
  late TdObject chat, story;
  var permission = 'canSendMessageToUserResultOk';
  var current = true, switchOnRead = false;
  var boosts = 0, price = 0;
  setUp(() {
    chat = user;
    current = true;
    switchOnRead = false;
    permission = 'canSendMessageToUserResultOk';
    boosts = 0;
    price = 0;
    sent = [];
    story = {
      '@type': 'story',
      'poster_chat_id': 24,
      'id': 81,
      'can_be_replied': true,
      'can_be_forwarded': true,
    };
  });

  Future<TdObject> query(TdObject request) async {
    switch (request.type) {
      case 'getChat':
        return chat;
      case 'canSendMessageToUser':
        expect(request['only_local'], isFalse);
        expect(request['user_id'], 24);
        return {'@type': permission};
      case 'getStory':
        expect(request['only_local'], isFalse);
        if (switchOnRead) current = false;
        return story;
      case 'getSupergroup':
        return {
          '@type': 'supergroup',
          'id': 88,
          'is_channel': false,
          'status': {'@type': 'chatMemberStatusMember'},
        };
      case 'getSupergroupFullInfo':
        return {
          '@type': 'supergroupFullInfo',
          'my_boost_count': boosts,
          'unrestrict_boost_count': 2,
          'outgoing_paid_message_star_count': price,
        };
      case 'sendMessage':
        sent.add(request);
        return {'@type': 'message', 'chat_id': request['chat_id']};
      default:
        throw StateError('Unexpected request');
    }
  }

  StoryActions actions() => StoryActions(24, 81, query, () => current);

  test(
    'story reply keeps the original user text, destination, draft and story',
    () async {
      const body = '  t.me/example @example\nend  ';
      expect(await actions().send(28, reply: body), isFalse);
      expect(await actions().send(24, reply: '  '), isFalse);
      expect(await actions().send(24, reply: body), isTrue);
      expect(sent.single['reply_to'], {
        '@type': 'inputMessageReplyToStory',
        ...reference,
      });
      final content = sent.single.obj('input_message_content')!;
      expect(content.obj('text')!.str('text'), body);
      expect(content['clear_draft'], false);
      expect(sent.single.containsKey('options'), isFalse);
    },
  );
  test(
    'story forwards the reference only, never uploads a media copy',
    () async {
      expect(await actions().send(24), isTrue);
      expect(sent.single['input_message_content'], {
        '@type': 'inputMessageStory',
        ...reference,
      });
      for (final ref in ['messageStory', 'messageReplyToStory']) {
        final message = TDParse.message({
          '@type': 'message',
          'chat_id': 28,
          'id': 80,
          'date': 100,
          'content': ref == 'messageStory'
              ? {'@type': ref, ...reference}
              : {
                  '@type': 'messageText',
                  'text': {'@type': 'formattedText', 'text': 'hello'},
                },
          if (ref != 'messageStory') 'reply_to': {'@type': ref, ...reference},
        });
        expect(message?.storyReference, (poster: 24, id: 81));
      }
    },
  );
  test(
    'secret, paid, deleted and stale recipients never receive story or quick replies',
    () async {
      for (final result in [
        'canSendMessageToUserResultUserHasPaidMessages',
        'canSendMessageToUserResultUserIsDeleted',
        'canSendMessageToUserResultUserRestrictsNewChats',
      ]) {
        permission = result;
        expect(await actions().send(24), isFalse);
        expect(await resolveNotificationReply(chat, query), isFalse);
      }
      permission = 'canSendMessageToUserResultOk';
      expect(await resolveNotificationReply(chat, query), isTrue);
      expect(
        await resolveNotificationReply(
          chat,
          (_) async => throw StateError('offline'),
        ),
        isFalse,
      );
      chat = {
        ...user,
        'type': {'@type': 'chatTypeSecret'},
      };
      expect(await actions().send(24), isFalse);
      chat = user;
      switchOnRead = true;
      await expectLater(actions().send(24), throwsStateError);
      expect(sent, isEmpty);
    },
  );
  test(
    'changed owner or revoked story permissions stop a pending action',
    () async {
      story['can_be_forwarded'] = false;
      expect(await actions().send(24), isFalse);
      story['can_be_replied'] = false;
      expect(await actions().send(24, reply: 'text'), isFalse);
      story['can_be_forwarded'] = true;
      story['poster_chat_id'] = 25;
      expect(await actions().send(24), isFalse);
      expect(sent, isEmpty);
    },
  );
  test(
    'group stories require both media permissions or earned exemption and no charge',
    () async {
      chat = {
        '@type': 'chat',
        'id': -88,
        'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 88},
        'permissions': {'can_send_photos': true, 'can_send_videos': false},
      };
      expect(await actions().send(-88), isFalse);
      boosts = 2;
      price = 3;
      expect(await actions().send(-88), isFalse);
      price = 0;
      expect(await actions().send(-88), isTrue);
      expect(sent.single['chat_id'], -88);
    },
  );
}
