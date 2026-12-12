import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/keyword_blocker.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChatMessage _msg(
  String text, {
  int id = 1,
  int? senderId,
  String? contentType,
  MemberRole? role,
  String? senderName,
  TdFileRef? image,
  int? stickerFileId,
  MessageVoice? voice,
}) =>
    ChatMessage(
      id: id,
      isOutgoing: false,
      text: text,
      date: 1,
      senderId: senderId,
      contentType: contentType,
      senderRole: role,
      senderName: senderName,
      image: image,
      stickerFileId: stickerFileId,
      voice: voice,
    );

Future<void> _init({Map<String, Object> values = const {}}) async {
  SharedPreferences.setMockInitialValues({'spamBlockKeywordsEnabled': true, ...values});
  final prefs = await SharedPreferences.getInstance();
  KeywordBlocker.shared.initialize(prefs);
}

void main() {
  test('missing preference defaults off; saved choices are preserved', () async {
    SharedPreferences.setMockInitialValues({});
    KeywordBlocker.shared.initialize(await SharedPreferences.getInstance());
    expect(KeywordBlocker.shared.filteringEnabled, isFalse);
    for (final value in [true, false]) {
      await _init(values: {'spamBlockKeywordsEnabled': value});
      expect(KeywordBlocker.shared.filteringEnabled, value);
    }
  });
  group('KeywordBlocker', () {
    test('migrates legacy keyword list', () async {
      await _init(values: {'spamBlockKeywords': ['广告']});
      final blocker = KeywordBlocker.shared;
      expect(blocker.keywords, ['广告']);
      expect(blocker.matches('这里有广告推送'), isTrue);
      expect(blocker.matches('普通消息'), isFalse);
    });

    test('matches plain keyword and regex rules with whitelist exemption', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.add('广告');
      blocker.add('re:\\d{6,}');
      expect(blocker.matches('这里有广告推送'), isTrue);
      expect(blocker.matches('验证码 123456'), isTrue);
      expect(blocker.matches('短码 123'), isFalse);

      blocker.addWhitelistWord('官方广告');
      expect(blocker.matches('官方广告位招商'), isFalse);
      expect(blocker.matches('纯广告推送'), isTrue);
    });

    test('word boundary restricts plain keywords', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.add('red');
      blocker.setWordBoundary(true);
      expect(blocker.matches('red'), isTrue);
      expect(blocker.matches('a red flag'), isTrue);
      expect(blocker.matches('reds are nice'), isFalse);
      expect(blocker.matches('shredded'), isFalse);
    });

    test('content-type rules match message kinds', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.setContentTypeEnabled('link', true);
      expect(blocker.matchesMessage(_msg('see https://bit.ly/x')), isTrue);
      expect(blocker.matchesMessage(_msg('plain text')), isFalse);

      blocker.setContentTypeEnabled('forward', true);
      final forwarded = _msg('check this');
      forwarded.forwardOrigin = 'some chat';
      expect(blocker.matchesMessage(forwarded), isTrue);
      expect(blocker.matchesMessage(_msg('not forwarded')), isFalse);

      blocker.setContentTypeEnabled('media', true);
      expect(blocker.matchesMessage(_msg('', image: TdFileRef(id: 9))), isTrue);

      blocker.setContentTypeEnabled('sticker', true);
      expect(blocker.matchesMessage(_msg('', stickerFileId: 5)), isTrue);

      blocker.setContentTypeEnabled('voice', true);
      expect(
        blocker.matchesMessage(
          _msg(
            '',
            voice: MessageVoice(file: TdFileRef(id: 7), duration: 3),
          ),
        ),
        isTrue,
      );
    });

    test('whitelisted domains exempt the link rule', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.setContentTypeEnabled('link', true);
      blocker.addWhitelistDomain('example.com');
      expect(blocker.matchesMessage(_msg('https://example.com/ok')), isFalse);
      expect(blocker.matchesMessage(_msg('https://bit.ly/x')), isTrue);
    });

    test('admin/owner bypass and trusted senders are exempt', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.setContentTypeEnabled('link', true);
      expect(
        blocker.matchesMessage(
          _msg('https://bit.ly/x', role: MemberRole.admin),
        ),
        isFalse,
      );
      expect(
        blocker.matchesMessage(_msg('https://bit.ly/x', role: MemberRole.member)),
        isTrue,
      );
      blocker.addTrustedSender('@friend');
      expect(
        blocker.matchesMessage(
          _msg('https://bit.ly/x', senderName: '@friend'),
        ),
        isFalse,
      );
    });

    test('repeat rule blocks repeated identical text', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.setRuleEnabled('bh.repeat', true);
      blocker.updateBehaviorConfig('repeat', {
        'kind': 'repeat',
        'count': 3,
        'windowSeconds': 60,
      });
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final hash = 'spam text'.hashCode;
      SpamSample sample() =>
          SpamSample(senderId: 7, textHash: hash, contentType: null, unixTime: now);
      // 当前消息 + 2 条前置 = 3 次，命中。
      expect(
        blocker.matchesMessage(
          _msg('spam text', senderId: 7),
          recentSamples: [sample(), sample(), sample()],
        ),
        isTrue,
      );
      // 当前消息 + 1 条前置 = 2 次，不命中。
      expect(
        blocker.matchesMessage(
          _msg('spam text', senderId: 7),
          recentSamples: [sample(), sample()],
        ),
        isFalse,
      );
    });

    test('flood rule blocks message bursts from one sender', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.setRuleEnabled('bh.flood', true);
      blocker.updateBehaviorConfig('flood', {
        'kind': 'flood',
        'count': 5,
        'windowSeconds': 10,
      });
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      SpamSample sample(int i) =>
          SpamSample(senderId: 3, textHash: i, contentType: null, unixTime: now);
      expect(
        blocker.matchesMessage(
          _msg('another', senderId: 3),
          recentSamples: [for (var i = 0; i < 5; i++) sample(i)],
        ),
        isTrue,
      );
      expect(
        blocker.matchesMessage(
          _msg('another', senderId: 3),
          recentSamples: [for (var i = 0; i < 4; i++) sample(i)],
        ),
        isFalse,
      );
    });

    test('all-caps and emoji behavior rules', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.setRuleEnabled('bh.allCaps', true);
      expect(blocker.matchesMessage(_msg('HELLO WORLD')), isTrue);
      expect(blocker.matchesMessage(_msg('Hello World')), isFalse);
      expect(blocker.matchesMessage(_msg('HELLO')), isFalse);

      blocker.setRuleEnabled('bh.emoji', true);
      expect(blocker.matchesMessage(_msg('🎉🎉🎉🎉🎉')), isTrue);
      expect(blocker.matchesMessage(_msg('🎉 ok')), isFalse);
    });

    test('suspicious domain rule covers built-ins, TLDs and custom domains', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.setRuleEnabled('bh.suspiciousDomain', true);
      expect(blocker.matchesMessage(_msg('visit bit.ly/x')), isTrue);
      expect(blocker.matchesMessage(_msg('visit evil.top/x')), isTrue);
      expect(blocker.matchesMessage(_msg('visit example.com')), isFalse);
      blocker.addCustomDomain('evil.example');
      expect(blocker.matchesMessage(_msg('visit evil.example/x')), isTrue);
    });

    test('rules and config persist across re-initialization', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      KeywordBlocker.shared.initialize(prefs);
      final blocker = KeywordBlocker.shared;
      blocker.add('广告');
      blocker.setContentTypeEnabled('link', true);
      blocker.setWordBoundary(true);
      blocker.addTrustedSender('@friend');
      blocker.setAdminBypass(false);

      KeywordBlocker.shared.initialize(prefs);
      expect(blocker.keywords, ['广告']);
      expect(blocker.isContentTypeEnabled('link'), isTrue);
      expect(blocker.wordBoundary, isTrue);
      expect(blocker.trustedSenders, ['@friend']);
      expect(blocker.adminBypass, isFalse);
    });

    test('disabled master switch disables filtering', () async {
      await _init();
      final blocker = KeywordBlocker.shared;
      blocker.add('广告');
      blocker.setFilteringEnabled(false);
      expect(blocker.matches('有广告'), isFalse);
      expect(
        blocker.matchesMessage(_msg('https://bit.ly/x')),
        isFalse,
      );
    });
  });
}
