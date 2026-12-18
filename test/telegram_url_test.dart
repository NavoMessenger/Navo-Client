import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/chat/link_handler.dart';
import 'package:navo/chat/oauth_link_handler.dart';
import 'package:navo/chat/telegram_link_parser.dart';
import 'package:navo/chat/telegram_url.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  group('TelegramUrl.normalize', () {
    test('accepts http(s) and tg links', () {
      expect(TelegramUrl.normalize('https://t.me/navo'), 'https://navo.social/navo');
      expect(
        TelegramUrl.normalize('http://example.com/a'),
        'http://example.com/a',
      );
      expect(TelegramUrl.normalize('tg://user?id=1'), 'tg://user?id=1');
      expect(TelegramUrl.normalize('t.me/foo'), 'https://navo.social/foo');
      expect(TelegramUrl.normalize('@foo'), 'https://navo.social/foo');
    });

    test('rejects unsafe schemes', () {
      expect(TelegramUrl.normalize(''), isNull);
      expect(TelegramUrl.normalize('javascript:alert(1)'), isNull);
      expect(TelegramUrl.normalize('mailto:a@b.com'), isNull);
      expect(TelegramUrl.isAllowed('https://ok.example'), isTrue);
    });
  });

  group('TelegramLinkParser', () {
    test('normalizes usernames, aliases and copied punctuation', () {
      expect(
        TelegramLinkParser.parse('@Natu')?.normalizedUrl,
        'https://t.me/Natu',
      );
      expect(
        TelegramLinkParser.parse('@Navo_App')?.normalizedUrl,
        'https://t.me/Navo_App',
      );
      expect(
        TelegramLinkParser.parse('“telegram.me/navo_app”。')?.normalizedUrl,
        'https://telegram.me/navo_app',
      );
      expect(
        TelegramLinkParser.parse('telegram.dog/navo_app')?.username,
        'navo_app',
      );
    });

    test('keeps complex links out of the simple fast path', () {
      expect(
        TelegramLinkParser.parse('https://t.me/navo_app/42')?.kind,
        TelegramLinkTargetKind.publicMessage,
      );
      expect(
        TelegramLinkParser.parse(
          'tg://resolve?domain=navo_app&start=x',
        )?.isSimplePublicUsername,
        isFalse,
      );
      expect(
        TelegramLinkParser.parse('https://t.me/+invite')?.kind,
        TelegramLinkTargetKind.invite,
      );
    });

    test('parses group and channel bot administrator invitations', () {
      final minimal = TelegramLinkParser.parseBotAdminInvite(
        TelegramLinkParser.parse(
          'https://t.me/hisou_bot?startchannel&admin=manage_chat',
        )!,
      );
      expect(minimal?.kind, BotAdminInviteKind.channel);
      expect(minimal?.rights, {'can_manage_chat'});

      final group = TelegramLinkParser.parseBotAdminInvite(
        TelegramLinkParser.parse(
          'https://t.me/hisou_bot?startgroup=start&admin=delete_messages+restrict_members+invite_users',
        )!,
      );
      expect(group?.kind, BotAdminInviteKind.group);
      expect(group?.username, 'hisou_bot');
      expect(group?.startParameter, 'start');
      expect(group?.rights, {
        'can_delete_messages',
        'can_restrict_members',
        'can_invite_users',
      });

      final channel = TelegramLinkParser.parseBotAdminInvite(
        TelegramLinkParser.parse(
          'https://t.me/hisou_bot?startchannel&admin=post_messages+edit_messages+delete_messages',
        )!,
      );
      expect(channel?.kind, BotAdminInviteKind.channel);
      expect(channel?.rights, {
        'can_post_messages',
        'can_edit_messages',
        'can_delete_messages',
      });
    });

    test('parses tg user ids without depending on TDLib link typing', () {
      final target = TelegramLinkParser.parse('tg://user?id=7311752263');
      expect(target?.kind, TelegramLinkTargetKind.user);
      expect(target?.userId, 7311752263);
      expect(target?.isUser, isTrue);

      expect(
        TelegramLinkParser.parse('tg://user?id=0')?.kind,
        TelegramLinkTargetKind.deepLink,
      );
      expect(
        TelegramLinkParser.parse('tg://user?id=not-a-number')?.kind,
        TelegramLinkTargetKind.deepLink,
      );
    });

    test('keeps deletion-cancellation links in the TDLib deep-link path', () {
      const link = 'tg://confirmphone?phone=%2B15551234567&hash=abc123';
      final target = TelegramLinkParser.parse(link);
      expect(target?.kind, TelegramLinkTargetKind.deepLink);
      expect(target?.normalizedUrl, link);
      expect(target?.opensExternally, isFalse);
    });

    test('keeps OAuth links and tokens in the TDLib deep-link path', () {
      const link =
          'tg://resolve?domain=oauth&startapp=0ol9_F8NO-qLGNdgJa88rnhK';
      final target = TelegramLinkParser.parse(link);
      expect(target?.kind, TelegramLinkTargetKind.deepLink);
      expect(target?.normalizedUrl, link);
      expect(target?.isSimplePublicUsername, isFalse);
      expect(target?.opensExternally, isFalse);
    });

    test('routes Telegram theme links to an external-capable target', () {
      final https = TelegramLinkParser.parse(
        'https://telegram.me/addtheme/NahidaModern',
      );
      expect(https?.kind, TelegramLinkTargetKind.externalTelegramPage);
      expect(https?.normalizedUrl, 'https://t.me/addtheme/NahidaModern');
      expect(https?.opensExternally, isTrue);

      final deepLink = TelegramLinkParser.parse(
        'tg://addtheme?slug=NahidaModern',
      );
      expect(deepLink?.kind, TelegramLinkTargetKind.externalTelegramPage);
      expect(deepLink?.normalizedUrl, 'https://t.me/addtheme/NahidaModern');
    });

    test('rejects emails and unsafe schemes', () {
      expect(TelegramLinkParser.parse('name@example.com'), isNull);
      expect(TelegramLinkParser.parse('@bad-name'), isNull);
      expect(TelegramLinkParser.parse('javascript:alert(1)'), isNull);
    });
  });

  group('ordinary web routing', () {
    test('accepts only normal HTTP links for the in-app browser', () {
      expect(
        normalizeOrdinaryWebUri('https://www.navo.im/privacy.html').toString(),
        'https://www.navo.im/privacy.html',
      );
      expect(
        normalizeOrdinaryWebUri('example.com/path').toString(),
        'https://example.com/path',
      );
      expect(normalizeOrdinaryWebUri('tg://resolve?domain=navo'), isNull);
      expect(normalizeOrdinaryWebUri('mailto:support@navo.im'), isNull);
      expect(normalizeOrdinaryWebUri('javascript:alert(1)'), isNull);
    });

    test('Telegram targets remain outside the ordinary browser classifier', () {
      expect(TelegramLinkParser.parse('@navo_app'), isNotNull);
      expect(TelegramLinkParser.parse('https://t.me/navo_app'), isNotNull);
    });
  });

  group('OAuth error presentation', () {
    const link = 'tg://resolve?domain=oauth&startapp=0ol9_F8NO-qLGNdgJa88rnhK';

    test(
      'keeps the exact OAuth URL and independently selected permissions',
      () {
        expect(oauthInfoRequest(link), {
          '@type': 'getOauthLinkInfo',
          'url': link,
          'in_app_origin': '',
        });
        expect(oauthMatchCodeRequest(link, '🦊'), {
          '@type': 'checkOauthRequestMatchCode',
          'url': link,
          'match_code': '🦊',
        });
        expect(
          oauthAcceptRequest(
            link,
            matchCode: '',
            allowWriteAccess: true,
            allowPhoneNumberAccess: false,
          ),
          {
            '@type': 'acceptOauthRequest',
            'url': link,
            'match_code': '',
            'allow_write_access': true,
            'allow_phone_number_access': false,
          },
        );
        expect(oauthDeclineRequest(link), {
          '@type': 'declineOauthRequest',
          'url': link,
        });
      },
    );

    test('prefers the hinted logged-in account over the active slot', () {
      final accounts = [
        AccountSummary(slot: 0, userId: 10, name: 'A', phone: ''),
        AccountSummary(slot: 2, userId: 20, name: 'B', phone: ''),
      ];
      expect(
        selectOauthDefaultAccount(
          accounts: accounts,
          activeSlot: 0,
          hintedUserId: 20,
        ).slot,
        2,
      );
      expect(
        selectOauthDefaultAccount(
          accounts: accounts,
          activeSlot: 0,
          hintedUserId: 99,
        ).slot,
        0,
      );
    });

    test('maps expired and invalid TDLib failures without exposing URLs', () {
      expect(
        oauthErrorMessage(
          TdError({'@type': 'error', 'code': 400, 'message': 'URL_EXPIRED'}),
        ),
        'oauthExpired',
      );
      expect(
        oauthErrorMessage(
          TdError({
            '@type': 'error',
            'code': 400,
            'message': 'OAUTH_REQUEST_INVALID',
          }),
        ),
        'oauthInvalid',
      );
      expect(oauthErrorMessage(StateError('secret')), 'oauthFailed');
    });
  });
}
