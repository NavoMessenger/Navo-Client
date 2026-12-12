import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  Map<String, dynamic> photo({required int fileId, int w = 640, int h = 480}) {
    return {
      '@type': 'photo',
      'minithumbnail': null,
      'sizes': [
        {
          '@type': 'photoSize',
          'type': 'm',
          'photo': {
            '@type': 'file',
            'id': fileId,
            'size': 12345,
            'expected_size': 12345,
            'local': {'@type': 'localFile', 'path': '', 'can_be_downloaded': true},
            'remote': {'@type': 'remoteFile', 'id': 'r$fileId', 'is_uploading_completed': true},
          },
          'width': w,
          'height': h,
        },
      ],
    };
  }

  test('pollAttachment parses poll-level and option pollMediaPhoto', () {
    final content = {
      '@type': 'messagePoll',
      'description': {
        '@type': 'formattedText',
        'text': '补充说明',
        'entities': <dynamic>[],
      },
      'media': {
        '@type': 'pollMediaPhoto',
        'photo': photo(fileId: 101, w: 800, h: 600),
        'video': null,
      },
      'poll': {
        '@type': 'poll',
        'id': '1',
        'question': {
          '@type': 'formattedText',
          'text': '有人说，AI编程也叫赛博NTR，你赞同吗？？',
          'entities': <dynamic>[],
        },
        'options': [
          {
            '@type': 'pollOption',
            'text': {'@type': 'formattedText', 'text': '赞同', 'entities': <dynamic>[]},
            'media': {
              '@type': 'pollMediaPhoto',
              'photo': photo(fileId: 201, w: 320, h: 320),
            },
            'voter_count': 10,
            'vote_percentage': 0,
            'is_chosen': false,
            'is_being_chosen': false,
          },
          {
            '@type': 'pollOption',
            'text': {'@type': 'formattedText', 'text': '不赞同', 'entities': <dynamic>[]},
            'media': {
              '@type': 'pollMediaPhoto',
              'photo': photo(fileId: 202, w: 320, h: 240),
            },
            'voter_count': 5,
            'vote_percentage': 0,
            'is_chosen': false,
            'is_being_chosen': false,
          },
          {
            '@type': 'pollOption',
            'text': {
              '@type': 'formattedText',
              'text': '保留意见',
              'entities': <dynamic>[],
            },
            'voter_count': 2,
            'vote_percentage': 0,
            'is_chosen': false,
            'is_being_chosen': false,
          },
        ],
        'total_voter_count': 17,
        'is_anonymous': true,
        'type': {'@type': 'pollTypeRegular', 'allow_multiple_answers': false},
        'is_closed': false,
      },
      'can_add_option': false,
    };

    final poll = TDParse.pollAttachment(content);
    expect(poll, isNotNull);
    expect(poll!.description, '补充说明');
    expect(poll.image?.id, 101);
    expect(poll.imageWidth, 800);
    expect(poll.imageHeight, 600);
    expect(poll.options, hasLength(3));
    expect(poll.options[0].image?.id, 201);
    expect(poll.options[0].imageWidth, 320);
    expect(poll.options[1].image?.id, 202);
    expect(poll.options[2].image, isNull);
  });

  test('pollMediaImage accepts legacy messagePhoto option media', () {
    final media = {
      '@type': 'messagePhoto',
      'photo': photo(fileId: 303, w: 100, h: 100),
      'caption': {'@type': 'formattedText', 'text': '', 'entities': <dynamic>[]},
    };
    expect(TDParse.pollMediaImage(media)?.id, 303);
    expect(TDParse.pollMediaSize(media), (100, 100));
  });

  test('reply quote prefers poll content over short auto quote and keeps media', () {
    final content = {
      '@type': 'message',
      'id': 2,
      'chat_id': -1001,
      'is_outgoing': false,
      'date': 1,
      'sender_id': {'@type': 'messageSenderChat', 'chat_id': -1001},
      'content': {
        '@type': 'messagePhoto',
        'photo': photo(fileId: 999),
        'caption': {'@type': 'formattedText', 'text': '', 'entities': <dynamic>[]},
      },
      'reply_to': {
        '@type': 'messageReplyToMessage',
        'chat_id': -1001,
        'message_id': 1,
        'quote': {
          '@type': 'textQuote',
          'text': {'@type': 'formattedText', 'text': 'Trakt', 'entities': <dynamic>[]},
          'position': 0,
          'is_manual': false,
        },
        'poll_option_id': '',
        'origin': {
          '@type': 'messageOriginChannel',
          'chat_id': -1001,
          'message_id': 1,
          'author_signature': '',
        },
        'origin_send_date': 1,
        'content': {
          '@type': 'messagePoll',
          'description': {
            '@type': 'formattedText',
            'text': '',
            'entities': <dynamic>[],
          },
          'media': {
            '@type': 'pollMediaPhoto',
            'photo': photo(fileId: 777, w: 200, h: 200),
          },
          'poll': {
            '@type': 'poll',
            'question': {
              '@type': 'formattedText',
              'text': 'Trakt 有股东投稿，Trakt 授权逻辑调整',
              'entities': <dynamic>[],
            },
            'options': <dynamic>[],
            'total_voter_count': 10,
            'type': {
              '@type': 'pollTypeRegular',
              'allow_multiple_answers': false,
            },
            'is_closed': false,
          },
        },
      },
    };

    final message = TDParse.message(content);
    expect(message, isNotNull);
    expect(message!.replyToPreview, 'Trakt 有股东投稿，Trakt 授权逻辑调整');
    expect(message.replyToImage?.id, 777);
    expect(message.replyToSenderUserId, -1001);
    expect(message.replyToQuoteIsManual, isFalse);
  });

  test('pollMediaImage coerces widened Map types from isolate', () {
    final media = <dynamic, dynamic>{
      '@type': 'pollMediaPhoto',
      'photo': <dynamic, dynamic>{
        '@type': 'photo',
        'sizes': [
          <dynamic, dynamic>{
            '@type': 'photoSize',
            'type': 'm',
            'photo': <dynamic, dynamic>{
              '@type': 'file',
              'id': 404,
              'size': 1,
              'expected_size': 1,
            },
            'width': 50,
            'height': 50,
          },
        ],
      },
    };
    // Simulate option map with widened nested media (as Map, not Map<String,dynamic>).
    final option = <String, dynamic>{
      '@type': 'pollOption',
      'text': {'@type': 'formattedText', 'text': '赞同'},
      'media': media,
      'voter_count': 0,
      'is_chosen': false,
    };
    final content = {
      '@type': 'messagePoll',
      'poll': {
        '@type': 'poll',
        'question': {'@type': 'formattedText', 'text': 'q'},
        'options': [option],
        'total_voter_count': 0,
        'type': {'@type': 'pollTypeRegular', 'allow_multiple_answers': false},
      },
    };
    final poll = TDParse.pollAttachment(content);
    expect(poll!.options.single.image?.id, 404);
  });
}
