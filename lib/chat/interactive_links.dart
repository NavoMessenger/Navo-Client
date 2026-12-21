import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/navo_router.dart';
import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../miniapp/mini_app_launcher.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'chat_picker_view.dart';

bool canUseAttachmentBot(
  TdObject bot,
  TdObject? allowed,
  ChatKind kind, {
  bool self = false,
}) {
  final field = switch (kind) {
    ChatKind.privateChat => 'user_chats',
    ChatKind.bot => 'bot_chats',
    ChatKind.group => 'group_chats',
    ChatKind.channel => 'channel_chats',
    _ => null,
  };
  return field != null &&
      (allowed == null || allowed['allow_$field'] == true) &&
      bot[self ? 'supports_self_chat' : 'supports_$field'] == true;
}

String? affiliateTerms(TdObject? program) {
  final params = program?.obj('parameters');
  final rate = params?.integer('commission_per_mille') ?? 0;
  final months = params?.integer('month_count') ?? -1;
  if (program?['end_date'] != 0 ||
      rate < 1 ||
      rate > 1000 ||
      months < 0 ||
      months > 36) {
    return null;
  }
  return AppStrings.t(AppStringKeys.navoAffiliateRate, {
    'value1': '${rate / 10}%',
    'value2': months == 0
        ? '∞'
        : AppStrings.t(AppStringKeys.navoMonths, {'value1': months}),
  });
}

/// Keep every prompt and mutation on the client that resolved the link.
class InteractiveLinks {
  InteractiveLinks(this.context, this.clientId, this.current);
  final BuildContext context;
  final int clientId;
  final bool Function() current;

  bool get active =>
      context.mounted &&
      current() &&
      !AppLockController.shared.locked &&
      !AppLockController.shared.decoyMode;

  Future<TdObject> ask(TdObject request) async {
    if (!active) throw StateError('Stale link');
    final response = await TdClient.shared.queryTo(request, clientId);
    if (!active) throw StateError('Stale link');
    return response;
  }

  Future<void> open(TdObject link) async {
    if (!active) return;
    try {
      switch (link.type) {
        case 'internalLinkTypeTextCompositionStyle':
          final name = link.str('style_name')!;
          final style = await ask({
            '@type': 'searchTextCompositionStyle',
            'name': name,
          });
          if (style.type != 'textCompositionStyle' ||
              name.isEmpty ||
              style.str('name') != name) {
            throw const FormatException();
          }
          final example = style.obj('english_example');
          if (!context.mounted ||
              !await confirmDialog(
                context,
                title: AppStringKeys.navoStyleAdd,
                message: [
                  style.str('title'),
                  example?.obj('source_text')?.str('text'),
                  example?.obj('result_text')?.str('text'),
                ].whereType<String>().join('\n\n'),
              )) {
            return;
          }
          await ask({'@type': 'addTextCompositionStyle', 'name': name});
          if (context.mounted) showToast(context, AppStringKeys.botEditSaved);
        case 'internalLinkTypeRequestManagedBot':
          await _createBot(link);
        case 'internalLinkTypeChatAffiliateProgram':
          await _affiliate(link);
        case 'internalLinkTypeAttachmentMenuBot':
          await _attachment(link);
      }
    } catch (_) {
      if (active && context.mounted) {
        showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
      }
    }
  }

  Future<TdObject> _bot(String name, {String? referral}) async {
    final chat = await ask(
      referral == null
          ? {'@type': 'searchPublicChat', 'username': name}
          : {
              '@type': 'searchChatAffiliateProgram',
              'username': name,
              'referrer': referral,
            },
    );
    if (chat.obj('type')?.type != 'chatTypePrivate') {
      throw const FormatException();
    }
    final id = chat.obj('type')!.int64('user_id')!;
    final bot = await ask({'@type': 'getUser', 'user_id': id});
    if (id <= 0 ||
        bot.int64('id') != id ||
        bot.obj('type')?.type != 'userTypeBot' ||
        bot.obj('verification_status')?['is_scam'] == true ||
        bot.obj('verification_status')?['is_fake'] == true) {
      throw const FormatException();
    }
    return bot;
  }

  Future<void> _createBot(TdObject link) async {
    final manager = link.str('manager_bot_username')!;
    final bot = await _bot(manager);
    await createManagedBot(bot, manager, link, viaLink: true);
  }

  Future<int?> createManagedBot(
    TdObject bot,
    String manager,
    TdObject link, {
    required bool viaLink,
  }) async {
    if (bot.obj('type')?.type != 'userTypeBot' ||
        bot.obj('type')?['can_manage_bots'] != true) {
      throw const FormatException();
    }
    var name =
        link.str('suggested_bot_name') ?? link.str('suggested_name') ?? '';
    var username =
        link.str('suggested_bot_username') ??
        link.str('suggested_username') ??
        '';
    if (!active || !context.mounted) return null;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.t(AppStringKeys.navoBotCreate)),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.navoBotManager, {
                'value1': '@$manager',
              }),
            ),
            TextFormField(
              initialValue: name,
              maxLength: 64,
              onChanged: (v) => name = v,
              decoration: InputDecoration(
                labelText: AppStrings.t(AppStringKeys.botEditName),
              ),
            ),
            TextFormField(
              initialValue: username,
              maxLength: 32,
              autocorrect: false,
              onChanged: (v) => username = v,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9_]')),
              ],
              decoration: InputDecoration(
                prefixText: '@',
                labelText: AppStrings.t(AppStringKeys.botEditUsernames),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(AppStrings.t(AppStringKeys.navoBotCreate)),
          ),
        ],
      ),
    );
    if (accepted != true || !active) return null;
    name = name.trim();
    username = username.trim();
    if (name.isEmpty ||
        name.runes.length > 64 ||
        !RegExp(r'^[A-Za-z0-9_]{1,32}$').hasMatch(username)) {
      throw const FormatException();
    }
    final check = await ask({
      '@type': 'checkBotUsername',
      'username': username,
      'is_secondary': !username.toLowerCase().endsWith('bot'),
    });
    if (check.type != 'checkChatUsernameResultOk') {
      throw const FormatException();
    }
    final result = await ask({
      '@type': 'createBot',
      'manager_bot_user_id': bot['id'],
      'name': name,
      'username': username,
      'via_link': viaLink,
    });
    if (result.type != 'user') throw const FormatException();
    if (context.mounted) {
      await confirmDialog(
        context,
        title: AppStringKeys.botEditSaved,
        message: '$name\n@$username',
        showCancel: false,
      );
    }
    return result.int64('id');
  }

  Future<void> _affiliate(TdObject link) async {
    final username = link.str('username')!;
    final bot = await _bot(username, referral: link.str('referrer') ?? '');
    final full = await ask({'@type': 'getUserFullInfo', 'user_id': bot['id']});
    final details = affiliateTerms(
      full.obj('bot_info')?.obj('affiliate_program'),
    );
    if (details == null) throw const FormatException();
    const account = {'@type': 'affiliateTypeCurrentUser'};
    final params = {'affiliate': account, 'bot_user_id': bot['id']};
    TdObject? connection;
    var offset = '';
    final offsets = <String>{};
    do {
      if (!offsets.add(offset)) throw const FormatException();
      final page = await ask({
        '@type': 'getConnectedAffiliatePrograms',
        'affiliate': account,
        'offset': offset,
        'limit': 100,
      });
      if (page.type != 'connectedAffiliatePrograms') {
        throw const FormatException();
      }
      connection = page
          .objects('programs')
          ?.where(
            (x) =>
                x['is_disconnected'] != true &&
                x.int64('bot_user_id') == bot.int64('id'),
          )
          .firstOrNull;
      offset = page.str('next_offset') ?? '';
    } while (offset.isNotEmpty && connection == null);
    if (connection == null) {
      if (!context.mounted ||
          !await confirmDialog(
            context,
            title: AppStringKeys.navoAffiliateJoin,
            message: '@$username\n$details',
          )) {
        return;
      }
      connection = await ask({'@type': 'connectAffiliateProgram', ...params});
    }
    final url = connection.str('url') ?? '';
    if (connection.int64('bot_user_id') != bot.int64('id') ||
        connection['is_disconnected'] == true ||
        url.isEmpty) {
      throw const FormatException();
    }
    if (context.mounted &&
        await confirmDialog(
          context,
          title: '@$username',
          message: url,
          confirmText: AppStringKeys.messageActionCopyLink,
        ) &&
        active) {
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted && active) {
        showToast(context, AppStringKeys.resourceBindingCopied);
      }
    }
  }

  Future<void> _attachment(TdObject link) async {
    final name = link.str('bot_username')!;
    final bot = await _bot(name);
    if (bot.obj('type')?['can_be_added_to_attachment_menu'] != true) {
      throw const FormatException();
    }
    final id = bot.int64('id')!;
    final info = await ask({
      '@type': 'getAttachmentMenuBot',
      'bot_user_id': id,
    });
    if (info.int64('bot_user_id') != id) throw const FormatException();
    final target = link.obj('target_chat')!;
    final types = target.obj('types');
    final int targetId;
    if (target.type == 'targetChatInternalLink') {
      final destination = target.obj('link')!;
      if (destination.type != 'internalLinkTypePublicChat') {
        throw const FormatException();
      }
      final chat = await ask({
        '@type': 'searchPublicChat',
        'username': destination.str('chat_username')!,
      });
      targetId = chat.int64('id')!;
    } else {
      if (target.type != 'targetChatChosen' &&
              target.type != 'targetChatCurrent' ||
          target.type == 'targetChatChosen' && types == null) {
        throw const FormatException();
      }
      if (!context.mounted) return;
      final picked = await NavoRouter.pushPage<ChatSummary>(
        context,
        ChatPickerView(
          chatFilter: (c) =>
              canUseAttachmentBot(info, types, c.kind, self: c.isSavedMessages),
        ),
      );
      if (picked == null || !active) return;
      targetId = picked.id;
    }
    final chat = await ask({'@type': 'getChat', 'chat_id': targetId});
    final chatType = chat.obj('type');
    final peer = chatType?.int64('user_id');
    final me = await ask({'@type': 'getMe'});
    final ChatKind kind;
    switch (chatType?.type) {
      case 'chatTypePrivate':
        if (peer == null) throw const FormatException();
        final user = await ask({'@type': 'getUser', 'user_id': peer});
        kind = user.obj('type')?.type == 'userTypeBot'
            ? ChatKind.bot
            : ChatKind.privateChat;
      case 'chatTypeSupergroup':
        kind = chatType?['is_channel'] == true
            ? ChatKind.channel
            : ChatKind.group;
      case 'chatTypeBasicGroup':
        kind = ChatKind.group;
      default:
        throw const FormatException();
    }
    if (!canUseAttachmentBot(
      info,
      types,
      kind,
      self: peer != null && peer == me.int64('id'),
    )) {
      throw const FormatException();
    }
    if (!context.mounted) return;
    if (info['is_added'] != true) {
      const terms = 'https://telegram.org/tos/mini-apps';
      final accept = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(AppStrings.t(AppStringKeys.navoAttachBot)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('@$name · ${chat.str('title') ?? ''}'),
              Text(AppStrings.t(AppStringKeys.navoAttachConsent)),
              TextButton(
                onPressed: () => launchUrl(Uri.parse(terms)),
                child: const Text(terms),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(AppStrings.t(AppStringKeys.navoAttachBot)),
            ),
          ],
        ),
      );
      if (accept != true || !active) return;
      await ask({
        '@type': 'toggleBotIsAddedToAttachmentMenu',
        'bot_user_id': id,
        'is_added': true,
        'allow_write_access': false,
      });
    }
    if (active && context.mounted) {
      await openMiniAppFromButton(
        context,
        chatId: targetId,
        botUserId: id,
        url: link.str('url') ?? '',
        title: name,
      );
    }
  }
}
