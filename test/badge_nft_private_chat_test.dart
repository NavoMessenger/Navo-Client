import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sender extends BadgeAccount {
  _Sender()
    : super(AccountSummary(slot: 15, userId: 456, name: 'Sender', phone: ''));
  bool active = true;
  int target = 765;
  String allowed = 'canSendMessageToUserResultOk';
  bool contact = false;
  String userType = 'userTypeRegular';
  String? shortName = 'nft';
  bool privateBot = true;
  int? permissionError;
  int grants = 0;
  final lookups = <Map<String, dynamic>>[];
  final messages = <Map<String, dynamic>>[];
  @override
  bool get valid => active;
  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> q) async {
    switch (q['@type']) {
      case 'canBotSendMessages':
        if (q['bot_user_id'] != 123) throw StateError('wrong bot');
        if (permissionError != null) throw TdError({'code': permissionError});
        return {'@type': 'ok'};
      case 'allowBotToSendMessages':
        if (q['bot_user_id'] != 123) throw StateError('wrong bot');
        grants++;
        permissionError = null;
        return {'@type': 'ok'};
      case 'searchPublicChat':
        lookups.add(q);
        return {
          'type': {
            '@type': privateBot ? 'chatTypePrivate' : 'chatTypeSupergroup',
            'user_id': 123,
          },
        };
      case 'searchWebApp':
        lookups.add(q);
        if (shortName == null) throw StateError('unavailable');
        return {
          '@type': 'foundWebApp',
          'web_app': {'short_name': shortName},
        };
      case 'getMe':
        return {'id': 456};
      case 'getUser':
        return {
          'id': 765,
          'type': {'@type': userType},
          'is_contact': contact,
        };
      case 'canSendMessageToUser':
        return {'@type': allowed};
      case 'createPrivateChat':
        return {
          '@type': 'chat',
          'id': 831,
          'type': {'@type': 'chatTypePrivate', 'user_id': target},
        };
      case 'sendMessage':
        messages.add(q);
        return {'@type': 'message', 'id': 22, 'chat_id': 831};
      default:
        throw StateError('unexpected query');
    }
  }
}

void main() {
  const id = '12345678-abcd-4234-8abc-123456789012';
  test(
    'Telegram notification consent is optional and account scoped',
    () async {
      SharedPreferences.setMockInitialValues({});
      final sender = _Sender();
      int prompts = 0;
      bool consent = false;
      Future<bool> attempt({bool manual = false}) => enableGiftNotifications(
        sender,
        manual: manual,
        ask: () async {
          prompts++;
          return consent;
        },
      );
      expect(await attempt(), badgeTestnetOrigin != null);
      if (badgeTestnetOrigin == null) {
        expect(sender.lookups, isEmpty);
        return;
      }
      sender.permissionError = 403;
      expect(await attempt(), false);
      expect(prompts, 0);
      sender.permissionError = 404;
      expect(await attempt(), false);
      consent = true;
      expect(await attempt(), false);
      expect(prompts, 1);
      expect(sender.grants, 0);
      expect(await attempt(manual: true), true);
      expect(await attempt(), true);
      expect(sender.grants, 1);
      expect(prompts, 2);
      sender.permissionError = 404;
      expect(
        await enableGiftNotifications(
          sender,
          ask: () async {
            sender.active = false;
            return true;
          },
        ),
        false,
      );
      expect(sender.grants, 1);
      expect(sender.messages, isEmpty);
    },
  );
  test(
    'invitation never identifies a recipient or badge in the public URL',
    () {
      expect(
        () => badgeInviteLink('not-valid'),
        throwsA(isA<CommunityPassportException>()),
      );
      expect(
        () => badgeMiniAppLink('$id&startapp=$id'),
        throwsA(isA<CommunityPassportException>()),
      );
      if (badgeTestnetOrigin == null) {
        expect(
          () => badgeMiniAppLink(id),
          throwsA(isA<CommunityPassportException>()),
        );
        expect(
          () => badgeInviteLink(id),
          throwsA(isA<CommunityPassportException>()),
        );
        return;
      }
      expect(
        badgeInviteLink(id).toString(),
        'https://ton-testnet.navo.im/invite#$id',
      );
      expect(
        badgeMiniAppLink(id).toString(),
        'https://t.me/hisou_bot/nft?startapp=$id',
      );
      expect(badgeInviteMessage(id), endsWith(badgeMiniAppLink(id).toString()));
      expect(badgeInviteMessage(id), isNot(contains('/invite')));
    },
  );
  test(
    'discover the named Mini App in the selected account without launching it',
    () async {
      final sender = _Sender();
      expect(
        await badgeDirectInviteAvailable(sender),
        badgeTestnetOrigin != null,
      );
      if (badgeTestnetOrigin == null) {
        expect(sender.lookups, isEmpty);
        return;
      }
      expect(sender.lookups, [
        {'@type': 'searchPublicChat', 'username': 'hisou_bot'},
        {
          '@type': 'searchWebApp',
          'bot_user_id': 123,
          'web_app_short_name': 'nft',
        },
      ]);
      sender.shortName = 'other';
      expect(await badgeDirectInviteAvailable(sender), isFalse);
      sender.shortName = null;
      expect(await badgeDirectInviteAvailable(sender), isFalse);
      sender.privateBot = false;
      expect(await badgeDirectInviteAvailable(sender), isFalse);
      expect(sender.lookups.last['@type'], 'searchPublicChat');
      sender.active = false;
      expect(await badgeDirectInviteAvailable(sender), isFalse);
      expect(sender.messages, isEmpty);
    },
  );
  test(
    'a non-contact private peer can receive only their own pending invitation',
    () async {
      final account = _Sender();
      bool pending = true;
      bool change = false;
      Future<void> send({bool direct = true}) => sendBadgeInviteMessage(
        account,
        765,
        id,
        direct: direct,
        isCurrent: () => account.active,
        stillPending: () async {
          if (change) account.active = false;
          return pending;
        },
      );
      final failed = throwsA(isA<CommunityPassportException>());
      for (final type in ['userTypeBot', 'userTypeDeleted']) {
        account.userType = type;
        await expectLater(send(), failed);
      }
      account.userType = 'userTypeRegular';
      account.allowed = 'canSendMessageToUserResultUserHasPaidMessages';
      await expectLater(send(), failed);
      account.allowed = 'canSendMessageToUserResultOk';
      account.target = 222;
      await expectLater(send(), failed);
      account.target = 765;
      pending = false;
      await expectLater(send(), failed);
      pending = true;
      change = true;
      await expectLater(send(), failed);
      expect(account.messages, isEmpty);
      account.active = true;
      change = false;
      await send();
      final out = account.messages.single;
      expect(out['chat_id'], 831);
      expect(out['options'], isNull);
      final content = out['input_message_content'];
      expect(content['clear_draft'], isFalse);
      expect(content['text']['text'], badgeInviteMessage(id));
      expect(content['link_preview_options']['is_disabled'], isTrue);
      account.contact = true;
      await send(direct: false);
      final web = account.messages.last['input_message_content'];
      expect(web['text']['text'], endsWith(badgeInviteLink(id).toString()));
      expect(web['link_preview_options']['is_disabled'], isFalse);
    },
    skip: badgeTestnetOrigin == null,
  );
}
