//
//  link_handler.dart
//
//  Opens a tapped link. t.me / tg:// links resolve in-app via TDLib
//  (getInternalLinkType → public chat / message / invite / phone) and open the
//  corresponding chat; ordinary web links use the platform's in-app browser.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'instant_article.dart';
import 'interactive_links.dart';
import '../call/call_history_page.dart';
import '../call/group/conference_invite.dart';
import '../gift/gift_auction_view.dart';
import '../miniapp/telegram_invoice_checkout.dart';
import '../miniapp/telegram_purchase_links.dart';
import '../premium/premium_gift_detail_view.dart';
import '../app/chat_open_request.dart';
import '../app/independent_window_coordinator.dart';
import '../app/navo_router.dart';
import '../boost/chat_boost_view.dart';
import '../call/group/group_call_ui.dart';
import '../chats/search_view.dart';
import '../community_passport/badge_link.dart';
import '../community_passport/badge_market_value.dart';
import '../community_passport/community_badge_models.dart' show badgeMarketEnabled;
import '../community_passport/community_passport_views.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../contacts/add_people_view.dart';
import '../contacts/contacts_view.dart';
import '../contacts/create_channel_view.dart';
import '../contacts/create_group_view.dart';
import '../gift/upgraded_gift_detail_view.dart';
import '../l10n/telegram_language_controller.dart';
import '../miniapp/mini_app_launcher.dart';
import '../moments/story_viewer_view.dart';
import '../moments/story_composer.dart';
import '../premium/premium_features_view.dart';
import '../profile/bot_permission_sheet.dart';
import '../settings/app_icon_controller.dart';
import '../settings/phone_ownership_confirmation_view.dart';
import '../settings/proxy_config.dart';
import '../settings/proxy_ownership_store.dart';
import '../settings/proxy_ping.dart';
import '../settings/proxy_ping_cancellation.dart';
import '../settings/proxy_view.dart';
import '../settings/web_proxy/web_proxy_store.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'invite_preview.dart';
import '../tdlib/td_flood_guard.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_apply_previews.dart';
import '../theme/background_store.dart';
import '../theme/theme_controller.dart';
import '../theme/theme_pack.dart';
import 'channel_direct_messages.dart';
import 'channel_link.dart';
import 'chat_folder_invite_sheet.dart';
import 'chat_message_navigation_scope.dart';
import 'chat_picker_view.dart';
import 'oauth_link_handler.dart';
import 'sticker_set_detail_view.dart';
import 'telegram_link_parser.dart';
import 'telegram_post_link.dart';
import 'ton_connect_link.dart';

int _linkOpenGeneration = 0;

enum TelegramLinkOrigin { inApp, externalOs }

/// Content-free counters sampled by the performance watchdog.
abstract final class TelegramLinkDiagnostics {
  static final Map<String, int> _values = <String, int>{};

  static Map<String, int> get debugSnapshot =>
      Map<String, int>.unmodifiable(_values);

  static void bump(String key) => _values[key] = (_values[key] ?? 0) + 1;
}

class _LinkOpenTransaction {
  const _LinkOpenTransaction({
    required this.generation,
    required this.accountSlot,
    required this.clientId,
    required this.recoveryGeneration,
  });

  final int generation;
  final int accountSlot;
  final int clientId;
  final int recoveryGeneration;

  bool get isCurrent =>
      generation == _linkOpenGeneration &&
      recoveryGeneration == TdClient.shared.recoveryGeneration &&
      TdClient.shared.isClientActiveForSlot(accountSlot, clientId);
}

Future<void> openLink(
  BuildContext context,
  String url, {
  TelegramLinkOrigin origin = TelegramLinkOrigin.inApp,
  StickerPreviewSender? onSendSticker,
}) async {
  invalidateTelegramOauthFlow();
  if (!badgeMarketEnabled && isBadgeMarketUrl(url.trim())) {
    ++_linkOpenGeneration;
    return;
  }
  if (url.startsWith('https://badge.navo.im/market/') && context.mounted) {
    ++_linkOpenGeneration;
    if (await openBadgeMarketLink(context, url) || !context.mounted) return;
  }
  final miniStart = BadgeLink.miniStart(url);
  if (miniStart != null && context.mounted) {
    ++_linkOpenGeneration;
    await openMiniAppFromWebAppLink(
      context,
      botUsername: 'hisou_bot',
      webAppShortName: 'mini',
      startParameter: miniStart,
    );
    return;
  }
  final badge = BadgeLink.parse(url);
  if (badge != null && context.mounted) {
    ++_linkOpenGeneration;
    NavoRouter.openPage(
      context,
      badge.personal
          ? CommunityBadgeWearDetailView.proof(token: badge.token)
          : CommunityBadgeClaimView(token: badge.token),
    );
    return;
  }
  final themePack = ThemePack.tryParseLink(url);
  if (themePack != null) {
    if (context.mounted) await applyThemePackFromLink(context, themePack);
    return;
  }

  if (ProxyConfig.isWebProxyLink(url)) {
    final webProxy = ProxyConfig.fromTelegramUrl(url);
    if (context.mounted) {
      if (webProxy != null) {
        await _addProxyFromLink(context, webProxy);
      } else {
        showToast(context, AppStringKeys.proxyAddFailed);
      }
    }
    return;
  }
  final target = TelegramLinkParser.parse(url);
  if (target == null) {
    final webUri = normalizeOrdinaryWebUri(url);
    if (webUri != null) {
      TelegramLinkDiagnostics.bump('in_app_web');
      await _openInAppBrowser(webUri);
    } else {
      TelegramLinkDiagnostics.bump('external_protocol');
      await _openExternalProtocol(url);
    }
    return;
  }
  if (target.opensExternally) {
    TelegramLinkDiagnostics.bump('telegram_external');
    final opened = await _openExternalProtocol(target.normalizedUrl);
    if (!opened && context.mounted) {
      showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
    }
    return;
  }
  TelegramLinkDiagnostics.bump(
    target.isSimplePublicUsername ? 'public_username' : 'telegram_deep_link',
  );

  final slot = TdClient.shared.activeSlot;
  final clientId = TdClient.shared.clientId(slot);
  if (clientId == null || clientId == 0) {
    if (context.mounted) {
      showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
    }
    return;
  }
  final transaction = _LinkOpenTransaction(
    generation: ++_linkOpenGeneration,
    accountSlot: slot,
    clientId: clientId,
    recoveryGeneration: TdClient.shared.recoveryGeneration,
  );
  try {
    await TdClient.shared.runWithClient(
      clientId,
      () => _openTelegramLink(
        context,
        target,
        transaction,
        origin,
        onSendSticker,
      ),
    );
  } catch (_) {
    if (transaction.isCurrent && context.mounted) {
      showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
    }
  }
}

Future<void> _openTelegramLink(
  BuildContext context,
  TelegramLinkTarget target,
  _LinkOpenTransaction transaction,
  TelegramLinkOrigin origin,
  StickerPreviewSender? onSendSticker,
) async {
  if (!transaction.isCurrent) {
    TelegramLinkDiagnostics.bump('stale_rejected');
    return;
  }
  if (!context.mounted) return;
  final nav = Navigator.of(context);
  final link = target.normalizedUrl;

  final proxy = ProxyConfig.fromTelegramUrl(link);
  if (proxy != null) {
    if (context.mounted) await _addProxyFromLink(context, proxy);
    return;
  }

  // TDLib currently reports tg://user?id=... as an unknown deep link on some
  // platforms/versions. Resolve this stable Telegram form ourselves so cold
  // starts and in-app taps share the same behavior on every platform.
  if (target.isUser) {
    TelegramLinkDiagnostics.bump('direct_user');
    final opened = await _openUser(context, nav, target.userId!);
    if (!opened && transaction.isCurrent && context.mounted) {
      showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
    }
    return;
  }

  final channelId = target.channelId;
  if (channelId != null) {
    bool current() => transaction.isCurrent && context.mounted;
    try {
      final chat = await resolveChannelLink(
        channelId,
        query: (request) =>
            TdClient.shared.queryTo(request, transaction.clientId),
        current: current,
      );
      if (!context.mounted || !transaction.isCurrent) return;
      if (chat == null) {
        showToast(context, AppStringKeys.chatTransferChatUnavailable);
        return;
      }
      await _openChat(context, nav, chat.int64('id'), resolvedChat: chat);
    } on TdError catch (error) {
      if (!context.mounted || !transaction.isCurrent) return;
      final denied = error.code == 403 ||
          error.message == 'CHANNEL_PRIVATE' ||
          error.message == 'CHANNEL_INVALID' ||
          error.message == "Can't access the chat";
      showToast(
        context,
        denied
            ? AppStringKeys.chatTransferChatUnavailable
            : AppStringKeys.linkHandlerOpenTelegramLinkFailed,
      );
    }
    return;
  }

  if (target.isSimplePublicUsername) {
    TelegramLinkDiagnostics.bump('simple_fast_path');
    var usernameNotFound = false;
    final opened = await _openPublicChat(
      context,
      nav,
      target.username!,
      transaction: transaction,
      onUsernameNotFound: () => usernameNotFound = true,
    );
    if (!opened && transaction.isCurrent && context.mounted) {
      showToast(
        context,
        usernameNotFound
            ? AppStringKeys.linkHandlerUsernameNotFound
            : AppStringKeys.linkHandlerOpenTelegramLinkFailed,
      );
    }
    return;
  }

  final botAdminInvite = TelegramLinkParser.parseBotAdminInvite(target);
  if (botAdminInvite != null) {
    await _addBotToChannelFromLink(
      context,
      nav,
      botAdminInvite.username,
      invite: botAdminInvite,
    );
    return;
  }

  try {
    final type = await TdClient.shared.query({
      '@type': 'getInternalLinkType',
      'link': link,
    });
    TelegramLinkDiagnostics.bump('tdlib_type_resolved');
    if (!transaction.isCurrent) {
      TelegramLinkDiagnostics.bump('stale_rejected');
      return;
    }
    if (!context.mounted) return;
    switch (type.type) {
      case 'internalLinkTypePublicChat':
        final username = type.str('chat_username') ?? '';
        final opened = await _openPublicChat(
          context,
          nav,
          username,
          draftText: type.str('draft_text') ?? '',
          transaction: transaction,
        );
        if (!opened && transaction.isCurrent && context.mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.linkHandlerOpenTelegramLinkFailed),
          );
        }
      case 'internalLinkTypeMessage':
        final opened = await _openTelegramFallback(
          context,
          nav,
          link,
          transaction,
          canonicalUrl: type.str('url'),
        );
        if (!opened && transaction.isCurrent && context.mounted) {
          showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
        }
      case 'internalLinkTypeUserPhoneNumber':
        final user = await TdClient.shared.query({
          '@type': 'searchUserByPhoneNumber',
          'phone_number': type.str('phone_number') ?? '',
        });
        final uid = user.int64('id');
        if (uid != null) {
          final chat = await TdClient.shared.query({
            '@type': 'createPrivateChat',
            'user_id': uid,
            'force': false,
          });
          await _openChat(context, nav, chat.int64('id'));
        }
      case 'internalLinkTypeChatInvite':
        final invite = type.str('invite_link');
        if (context.mounted) {
          await _joinInvite(
            context,
            nav,
            invite != null && invite.isNotEmpty ? invite : link,
          );
        }
      case 'internalLinkTypeChatBoost':
        if (!context.mounted || !transaction.isCurrent) return;
        try {
          final info = await TdClient.shared.queryTo({
            '@type': 'getChatBoostLinkInfo',
            'url': type.str('url') ?? link,
          }, transaction.clientId);
          if (!transaction.isCurrent) return;
          final chatId = info.int64('chat_id') ?? 0;
          if (chatId != 0 && context.mounted) {
            await ChatBoostView.show(context, chatId: chatId, openSlots: true);
          } else if (context.mounted) {
            showToast(
              context,
              AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
            );
          }
        } catch (_) {
          if (transaction.isCurrent && context.mounted) {
            showToast(
              context,
              AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
            );
          }
        }
      case 'internalLinkTypeChatFolderInvite':
        if (context.mounted) {
          await _joinFolderInvite(context, type.str('invite_link') ?? link);
        }
      case 'internalLinkTypeBotStart':
        await _openBotStart(context, nav, type);
      case 'internalLinkTypeBotStartInGroup':
        if (context.mounted) await _openBotStartInGroup(context, nav, type);
      case 'internalLinkTypeMessageDraft':
        if (context.mounted) await _shareDraft(context, nav, type);
      case 'internalLinkTypeSavedMessages':
        await _openSavedMessages(context, nav);
      case 'internalLinkTypeStickerSet':
        await _openStickerSet(
          context,
          nav,
          type.str('sticker_set_name') ?? '',
          onSendSticker: onSendSticker,
        );
      case 'internalLinkTypeBackground':
        if (context.mounted) {
          await _openBackgroundLink(context, type.str('background_name') ?? '');
        }
      case 'internalLinkTypeSearch':
        if (context.mounted) {
          unawaited(NavoRouter.pushPage<void>(context, const SearchView()));
        }
      case 'internalLinkTypeAuthenticationCode':
        await TdClient.shared.query({
          '@type': 'checkAuthenticationCode',
          'code': type.str('code') ?? '',
        });
      case 'internalLinkTypeUserToken':
        final user = await TdClient.shared.query({
          '@type': 'searchUserByToken',
          'token': type.str('token') ?? '',
        });
        final uid = user.int64('id');
        if (uid != null) await _openUser(context, nav, uid);
      case 'internalLinkTypeDirectMessagesChat':
        final username = type.str('channel_username') ?? '';
        if (username.isEmpty) break;
        try {
          final chatId = await _resolvePublicChatId(username);
          if (chatId == null || chatId == 0) break;
          final chat = await TdClient.shared.query({
            '@type': 'getChat',
            'chat_id': chatId,
          });
          if (context.mounted) {
            await openChannelDirectMessages(
              context,
              chatId: chatId,
              title: chat.str('title') ?? username,
            );
          }
        } catch (_) {
          if (context.mounted) {
            showToast(context, AppStrings.t(AppStringKeys.channelDmNotEnabled));
          }
        }
      case 'internalLinkTypeBusinessChat':
        await _openBusinessChat(context, nav, type.str('link_name') ?? '');
      case 'internalLinkTypeProxy':
        final proxy = type.obj('proxy');
        if (proxy != null && context.mounted) {
          await _addProxyFromLink(context, ProxyConfig.fromTdProxy(proxy));
        } else if (context.mounted) {
          showToast(context, AppStrings.t(AppStringKeys.proxyAddFailed));
        }
      case 'internalLinkTypeSettings':
        if (!context.mounted) return;
        final opened = await _openSettingsLink(context, type.obj('section'));
        if (!context.mounted) return;
        if (!opened) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
          );
        }
      case 'internalLinkTypeGiftCollection':
        if (!context.mounted) return;
        final owner = type.obj('gift_owner');
        final userId = owner?.type == 'messageSenderUser'
            ? owner?.int64('user_id')
            : null;
        if (userId != null && userId != 0) {
          await NavoRouter.openUserProfile(context, userId: userId);
        } else if (context.mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
          );
        }
      case 'internalLinkTypeUpgradedGift':
        if (!context.mounted) return;
        final name = (type.str('name') ?? '').trim();
        if (name.isEmpty) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
          );
          return;
        }
        await openUpgradedGiftDetail(context, giftName: name);
      case 'internalLinkTypePremiumGiftCode':
        if (context.mounted && transaction.isCurrent) {
          await openNavoGiftCode(context, type.str('code') ?? '');
        }
      case 'internalLinkTypeInvoice':
        if (context.mounted && transaction.isCurrent) {
          await openTelegramInvoiceCheckout(
            context,
            inputInvoice: {
              '@type': 'inputInvoiceName',
              'name': type.str('invoice_name') ?? '',
            },
            clientId: transaction.clientId,
          );
        }
      case 'internalLinkTypePremiumGiftPurchase':
      case 'internalLinkTypeStarPurchase':
        if (context.mounted && transaction.isCurrent) {
          await openTelegramPurchaseLink(
            context,
            type,
            transaction.clientId,
            () => transaction.isCurrent,
          );
        }
      case 'internalLinkTypeRestorePurchases':
        if (context.mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
          );
        }
      case 'internalLinkTypeQrCodeAuthentication':
        if (context.mounted) await _confirmQrAuthentication(context, link);
      case 'internalLinkTypeTonConnect':
        await openTonConnectLink(
          context,
          type,
          isCurrent: () => transaction.isCurrent,
        );
      case 'internalLinkTypeWebApp':
        if (context.mounted) {
          await openMiniAppFromWebAppLink(
            context,
            botUsername: type.str('bot_username') ?? '',
            webAppShortName: type.str('web_app_short_name') ?? '',
            startParameter: type.str('start_parameter') ?? '',
          );
        }
      case 'internalLinkTypeMainWebApp':
        if (context.mounted) {
          await openMiniAppFromMainWebAppLink(
            context,
            botUsername: type.str('bot_username') ?? '',
            startParameter: type.str('start_parameter') ?? '',
          );
        }
      // —— 官方 tg:// 深链对齐：新建 / 页面类 ——
      case 'internalLinkTypeNewPrivateChat':
        if (!context.mounted) return;
        await NavoRouter.pushPage<void>(context, const AddPeopleView());
      case 'internalLinkTypeNewGroupChat':
        if (!context.mounted) return;
        await NavoRouter.pushPage<void>(context, const CreateGroupView());
      case 'internalLinkTypeNewChannelChat':
        if (!context.mounted) return;
        await NavoRouter.pushPage<void>(context, const CreateChannelView());
      case 'internalLinkTypeContactsPage':
        if (!context.mounted) return;
        await NavoRouter.pushPage<void>(context, const ContactsView());
      case 'internalLinkTypeMyProfilePage':
        if (!context.mounted) return;
        try {
          final me = await TdClient.shared.query({'@type': 'getMe'});
          final meId = me.int64('id');
          if (meId != null && meId != 0) {
            await _openUser(context, nav, meId);
          } else if (context.mounted) {
            showToast(
              context,
              AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
            );
          }
        } catch (_) {
          if (context.mounted) {
            showToast(
              context,
              AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
            );
          }
        }
      case 'internalLinkTypePremiumFeaturesPage':
        if (!context.mounted) return;
        await NavoRouter.pushPage<void>(context, const PremiumFeaturesView());
      case 'internalLinkTypeLanguagePack':
        if (!context.mounted) return;
        await TelegramLanguageController.shared.setSelectedPack(
          type.str('language_pack_id')?.trim(),
        );
      case 'internalLinkTypeStory':
        if (!context.mounted) return;
        await _openStory(
          context,
          nav,
          type.str('story_poster_username') ?? '',
          storyId: type.int64('story_id'),
        );
      case 'internalLinkTypeLiveStory':
        if (!context.mounted) return;
        await _openStory(context, nav, type.str('story_poster_username') ?? '');
      case 'internalLinkTypeBotAddToChannel':
        if (!context.mounted) return;
        await _addBotToChannelFromLink(
          context,
          nav,
          type.str('bot_username') ?? '',
        );
      case 'internalLinkTypePhoneNumberConfirmation':
        final phone = type.str('phone_number') ?? '';
        final hash = type.str('hash') ?? '';
        if (phone.isEmpty || hash.isEmpty || !context.mounted) return;
        final me = await TdClient.shared.queryTo({
          '@type': 'getMe',
        }, transaction.clientId);
        if (!transaction.isCurrent || !context.mounted) return;
        final currentPhone = me.str('phone_number') ?? '';
        String digits(String value) => value.replaceAll(RegExp(r'\D'), '');
        if (digits(phone) != digits(currentPhone)) {
          showToast(context, AppStringKeys.privacyCancelDeletionWrongAccount);
          return;
        }
        await NavoRouter.pushPage<void>(
          context,
          PhoneOwnershipConfirmationView(
            phoneNumber: phone,
            hash: hash,
            accountSlot: transaction.accountSlot,
            clientId: transaction.clientId,
          ),
        );
      case 'internalLinkTypeGroupCall':
        if (transaction.isCurrent && context.mounted) {
          await openConferenceInvite(
            context,
            type.str('invite_link') ?? '',
            clientId: transaction.clientId,
          );
        }
      case 'internalLinkTypeGiftAuction':
        if (transaction.isCurrent && context.mounted) {
          await NavoRouter.pushPage<void>(
            context,
            GiftAuctionView(
              auction: type.str('auction_id') ?? '',
              clientId: transaction.clientId,
            ),
          );
        }
      case 'internalLinkTypeCallsPage':
        if (context.mounted && transaction.isCurrent) {
          await NavoRouter.pushPage<void>(context, const CallHistoryPage());
        }
      case 'internalLinkTypeInstantView':
        final uri = normalizeOrdinaryWebUri(type.str('url') ?? '');
        final fallback =
            normalizeOrdinaryWebUri(type.str('fallback_url') ?? '') ?? uri;
        if (uri == null || fallback == null) throw const FormatException();
        try {
          final page = await TdClient.shared.queryTo({
            '@type': 'getWebPageInstantView',
            'url': uri.toString(),
            'only_local': false,
          }, transaction.clientId);
          if (!transaction.isCurrent || !context.mounted) return;
          final blocks = articleBlocks(page);
          if (blocks.isEmpty || page['is_full'] != true)
            throw const FormatException();
          await NavoRouter.pushPage<void>(
            context,
            InstantArticle(
              blocks: blocks,
              url: uri,
              rtl: page['is_rtl'] == true,
              slot: transaction.accountSlot,
              clientId: transaction.clientId,
              openOriginal: () => _openInAppBrowser(uri),
            ),
          );
        } catch (_) {
          if (transaction.isCurrent && context.mounted)
            await _openInAppBrowser(fallback);
        }
      case 'internalLinkTypeNewStory':
        if (!transaction.isCurrent || !context.mounted) return;
        final kind = type.obj('content_type')?.type;
        if (kind == null || kind == 'storyContentTypePhoto') {
          await openStoryComposer(context);
        } else {
          showToast(context, AppStringKeys.linkHandlerUnsupportedTelegramLink);
        }
      case 'internalLinkTypeStoryAlbum':
        if (!transaction.isCurrent || !context.mounted) return;
        await _openStory(
          context,
          nav,
          type.str('story_album_owner_username') ?? '',
          albumId: type.integer('story_album_id'),
        );
      case 'internalLinkTypeVideoChat':
        final publicChat = await TdClient.shared.queryTo({
          '@type': 'searchPublicChat',
          'username': type.str('chat_username') ?? '',
        }, transaction.clientId);
        if (!transaction.isCurrent || !context.mounted) return;
        await openGroupCall(
          context,
          publicChat.int64('id')!,
          inviteHash: type.str('invite_hash') ?? '',
        );
      case 'internalLinkTypeGame':
        final botChat = await TdClient.shared.queryTo({
          '@type': 'searchPublicChat',
          'username': type.str('bot_username') ?? '',
        }, transaction.clientId);
        if (!transaction.isCurrent || !context.mounted) return;
        final botId = botChat.obj('type')?.int64('user_id');
        if (botId == null) throw StateError('Game owner is not a bot');
        final bot = await TdClient.shared.queryTo({
          '@type': 'getUser',
          'user_id': botId,
        }, transaction.clientId);
        if (!transaction.isCurrent || !context.mounted) return;
        if (bot.obj('type')?.type != 'userTypeBot') {
          throw StateError('Game owner is not a bot');
        }
        final shortName = type.str('game_short_name') ?? '';
        if (shortName.isEmpty) throw StateError('Missing game name');
        final target = await NavoRouter.pushPage<ChatSummary>(
          context,
          const ChatPickerView(title: AppStringKeys.chatForwardToTitle),
        );
        if (target == null || !transaction.isCurrent || !context.mounted)
          return;
        await TdClient.shared.queryTo({
          '@type': 'sendMessage',
          'chat_id': target.id,
          'input_message_content': {
            '@type': 'inputMessageGame',
            'bot_user_id': botId,
            'game_short_name': shortName,
          },
        }, transaction.clientId);
      case 'internalLinkTypeChatSelection':
        if (!context.mounted) return;
        final selected = await NavoRouter.pushPage<ChatSummary>(
          context,
          const ChatPickerView(),
        );
        if (context.mounted && transaction.isCurrent && selected != null) {
          await _openChat(context, nav, selected.id, transaction: transaction);
        }
      case 'internalLinkTypeAttachmentMenuBot':
      case 'internalLinkTypeChatAffiliateProgram':
      case 'internalLinkTypeRequestManagedBot':
      case 'internalLinkTypeTextCompositionStyle':
        if (!context.mounted) return;
        await InteractiveLinks(
          context,
          transaction.clientId,
          () => transaction.isCurrent,
        ).open(type);
      case 'internalLinkTypePassportDataRequest':
        if (!context.mounted) return;
        showToast(
          context,
          AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
        );
      case 'internalLinkTypeOauth':
        if (!context.mounted) return;
        if (origin == TelegramLinkOrigin.inApp) {
          await showInAppOauthSafetyNotice(context);
          return;
        }
        try {
          await openTelegramOauthLink(context, url: type.str('url') ?? link);
        } catch (error) {
          if (context.mounted) await reportOauthError(context, error);
        }
      case 'internalLinkTypeTheme':
        TelegramLinkDiagnostics.bump('telegram_external');
        final opened = await _openExternalProtocol(link);
        if (!opened && context.mounted) {
          showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
        }
      case 'internalLinkTypeUnknownDeepLink':
        final opened = await _openTelegramFallback(context, nav, link, transaction);
        if (opened) TelegramLinkDiagnostics.bump('fallback_opened');
        if (!opened) await _showDeepLinkInfo(link);
        if (!opened && transaction.isCurrent && context.mounted) {
          showToast(context, AppStringKeys.linkHandlerUnsupportedTelegramLink);
        }
      default:
        final opened = await _openTelegramFallback(context, nav, link, transaction);
        if (opened) TelegramLinkDiagnostics.bump('fallback_opened');
        if (!opened && transaction.isCurrent && context.mounted) {
          showToast(context, AppStringKeys.linkHandlerUnsupportedTelegramLink);
        }
    }
  } catch (error) {
    if (!transaction.isCurrent || !context.mounted) return;
    if (error is TdError && isRateLimited(error)) {
      showToast(context, AppStringKeys.resourceOpenRateLimited);
      return;
    }
    TelegramLinkDiagnostics.bump('tdlib_type_failed');
    final opened = await _openTelegramFallback(context, nav, link, transaction);
    if (opened) TelegramLinkDiagnostics.bump('fallback_opened');
    if (!opened && transaction.isCurrent && context.mounted) {
      showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
    }
  }
}

Future<bool> _openSettingsLink(
  BuildContext context,
  Map<String, dynamic>? section,
) async {
  if (section == null) return false;
  final type = section.type;
  final subsection = (section.str('subsection') ?? '').toLowerCase();
  if (type == 'settingsSectionDataAndStorage' &&
      subsection.startsWith('proxy')) {
    await NavoRouter.pushPage<void>(
      context,
      subsection == 'proxy/add-proxy'
          ? const ProxyEditView()
          : const ProxyView(),
    );
    return true;
  }
  return false;
}

Future<void> _addProxyFromLink(BuildContext context, ProxyConfig config) async {
  final action = await showGlassDialog<_ProxyLinkAction>(
    context: context,
    title: AppStringKeys.proxyAddProxy,
    message: AppStringKeys.proxyLinkPrompt,
    content: _ProxyLinkSheet(config: config, hosted: true),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(ctx).pop(_ProxyLinkAction.cancel),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.proxyAddProxy),
        emphasized: true,
        onTap: () => Navigator.of(ctx).pop(_ProxyLinkAction.add),
      ),
    ],
  );
  if (action != _ProxyLinkAction.add || !context.mounted) return;
  try {
    if (config.isWebProxy) await WebProxyStore.save(config);
    if (TdClient.shared.requestClientId != 0) {
      await TdClient.shared.applyProxyConfig(config);
    } else if (!config.isWebProxy) {
      throw StateError('TDLib client unavailable');
    }
    await ProxyConfig.save(config);
    await ProxyOwnershipStore.shared.markUserOwned(config.pingIdentity);
  } catch (_) {
    if (context.mounted) {
      showToast(context, AppStrings.t(AppStringKeys.proxyAddFailed));
    }
  }
}

enum _ProxyLinkAction { cancel, add }

class _ProxyLinkSheet extends StatefulWidget {
  const _ProxyLinkSheet({required this.config, this.hosted = false});
  final ProxyConfig config;
  final bool hosted;

  @override
  State<_ProxyLinkSheet> createState() => _ProxyLinkSheetState();
}

class _ProxyLinkSheetState extends State<_ProxyLinkSheet> {
  final _pingCancellation = ProxyPingCancellation();

  @override
  void dispose() {
    _pingCancellation.cancel();
    super.dispose();
  }

  bool _pinging = false;
  ProxyPingResult? _ping;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.config.isWebProxy) unawaited(_runPing());
    });
  }

  Future<void> _runPing() async {
    if (_pinging) return;
    setState(() {
      _pinging = true;
      _ping = null;
    });
    final result = await pingProxyConfig(
      widget.config,
      cancellation: _pingCancellation,
    );
    if (!mounted) return;
    setState(() {
      _pinging = false;
      _ping = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final config = widget.config;
    final pingOk = _ping?.ok == true;
    final pingFailed = _ping != null && !_ping!.ok;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: 0.06),
            c.groupedBackground,
          )
        : c.groupedBackground;
    final cardBorder = c.divider.withValues(alpha: isDark ? 0.55 : 0.7);

    final card = Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: cardBorder, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: context.colors.action.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              config.label,
              style: AppTextStyle.tiny(
                context.colors.action,
                weight: AppTextWeight.bold,
              ).copyWith(letterSpacing: 0.2),
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${config.server}:${config.port}',
              maxLines: 1,
              softWrap: false,
              style: AppTextStyle.bodyLarge(
                c.textPrimary,
                weight: AppTextWeight.bold,
              ).copyWith(height: 1.2, letterSpacing: -0.2),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _pingStatusRow(c, pingOk, pingFailed)),
              const SizedBox(width: 8),
              _pingActionChip(c),
            ],
          ),
        ],
      ),
    );

    if (widget.hosted) return card;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sheet),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 48, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 340),
      child: glassSurface(
        semantic: GlassSemantic.control,
        showShadow: true,
        borderRadius: BorderRadius.circular(AppRadius.sheet),
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    context.colors.action.withValues(alpha: 0.18),
                    context.colors.action.withValues(alpha: 0.08),
                  ],
                ),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: AppIcon(
                  HeroAppIcons.globe,
                  size: 24,
                  color: context.colors.action,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              AppStrings.t(AppStringKeys.proxyAddProxy),
              textAlign: TextAlign.center,
              style: AppTextStyle.title(
                c.textPrimary,
                weight: AppTextWeight.bold,
              ).copyWith(height: 1.2),
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.t(AppStringKeys.proxyLinkPrompt),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(
                c.textSecondary,
              ).copyWith(height: 1.35),
            ),
            const SizedBox(height: 14),
            card,
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _ProxyLinkButton(
                    label: AppStrings.t(AppStringKeys.countryPickerCancel),
                    onTap: () =>
                        Navigator.of(context).pop(_ProxyLinkAction.cancel),
                    filled: false,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ProxyLinkButton(
                    label: AppStrings.t(AppStringKeys.proxyAddProxy),
                    onTap: () =>
                        Navigator.of(context).pop(_ProxyLinkAction.add),
                    filled: true,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pingStatusRow(AppColors c, bool pingOk, bool pingFailed) {
    final Color iconColor;
    final String label;
    if (_pinging) {
      iconColor = context.colors.action;
      label = AppStrings.t(AppStringKeys.proxyPinging);
    } else if (pingOk) {
      iconColor = context.colors.action;
      label = AppStrings.t(AppStringKeys.proxyPingMs, {
        'value1': '${_ping!.milliseconds}',
      });
    } else if (pingFailed) {
      iconColor = context.colors.danger;
      label = AppStrings.t(AppStringKeys.proxyPingFailed);
    } else {
      iconColor = c.textTertiary;
      label = AppStrings.t(AppStringKeys.proxyPingHint);
    }

    return Row(
      children: [
        if (_pinging)
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator.adaptive(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation(context.colors.action),
            ),
          )
        else
          AppIcon(
            pingOk
                ? HeroAppIcons.check
                : pingFailed
                ? HeroAppIcons.circleMinus
                : HeroAppIcons.arrowsRotate,
            size: 14,
            color: iconColor,
          ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.footnote(
              pingFailed ? context.colors.danger : c.textSecondary,
              weight: pingOk ? AppTextWeight.semibold : AppTextWeight.regular,
            ),
          ),
        ),
      ],
    );
  }

  Widget _pingActionChip(AppColors c) {
    final busy = _pinging;
    return Material(
      color: context.colors.action.withValues(alpha: busy ? 0.08 : 0.12),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: busy ? null : _runPing,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            AppStrings.t(AppStringKeys.proxyPing),
            style: AppTextStyle.caption(
              context.colors.action.withValues(alpha: busy ? 0.45 : 1),
              weight: AppTextWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProxyLinkButton extends StatelessWidget {
  const _ProxyLinkButton({
    required this.label,
    required this.onTap,
    required this.filled,
  });

  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cancelBg = isDark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: 0.08),
            c.groupedBackground,
          )
        : c.groupedBackground;
    return Material(
      color: filled ? context.colors.action : cancelBg,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.control),
        onTap: onTap,
        child: SizedBox(
          height: 40,
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.body(
                filled ? context.colors.onAction : c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Resolve message links and recover supported peer links when TDLib can't
/// classify a URL. Never retry a failed lookup against a different account.
Future<bool> _openTelegramFallback(
  BuildContext context,
  NavigatorState nav,
  String link,
  _LinkOpenTransaction transaction, {
  String? canonicalUrl,
}) async {
  bool current() => transaction.isCurrent && context.mounted;
  if (!current()) return false;
  final url = canonicalUrl?.isNotEmpty == true ? canonicalUrl! : link;
  final address = TelegramPostLink.parse(url) ?? TelegramPostLink.parse(link);
  if (address != null || canonicalUrl != null) {
    try {
      final info = await TdClient.shared.queryTo({
        '@type': 'getMessageLinkInfo',
        'url': url,
      }, transaction.clientId);
      if (!current()) return false;
      final id = info.int64('chat_id');
      final chatId = id == null || id == 0
          ? info.obj('message')?.int64('chat_id')
          : id;
      if (chatId != null && chatId != 0) {
        final destination = telegramPostDestination(info, address);
        final messageId =
            destination.messageId ??
            await _resolveMessageIdForChat(chatId, destination.fallbackPost);
        if (!transaction.isCurrent || !context.mounted) return false;
        await _openChat(
          context,
          nav,
          chatId,
          initialMessageId: messageId,
          threadId: destination.threadId,
          forumTopicHint: address?.topic,
          transaction: transaction,
        );
        return true;
      }
    } on TdError catch (error) {
      if (!current() ||
          error.code == 403 ||
          isRateLimited(error) ||
          error.message == 'CHANNEL_PRIVATE') {
        return false;
      }
    } catch (_) {
      return false;
    }
  }

  if (!transaction.isCurrent || !context.mounted) return false;
  final channelId = address?.channelId;
  if (channelId != null) {
    try {
      final chat = await resolveChannelLink(
        channelId,
        query: (request) =>
            TdClient.shared.queryTo(request, transaction.clientId),
        current: current,
      );
      if (chat == null || !transaction.isCurrent || !context.mounted)
        return false;
      await _openChat(
        context,
        nav,
        chat.int64('id'),
        initialMessageId: address!.post << 20,
        forumTopicHint: address.topic,
        resolvedChat: chat,
        transaction: transaction,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  final target = TelegramLinkParser.parse(link);
  if (canonicalUrl != null && address == null) return false;
  final username = address?.username ?? target?.username;
  if (username == null) return false;
  return _openPublicChat(
    context,
    nav,
    username,
    initialMessageId: address?.post,
    forumTopicHint: address?.topic,
    transaction: transaction,
  );
}

Future<bool> _openUser(
  BuildContext context,
  NavigatorState nav,
  int userId,
) async {
  try {
    final chat = await TdClient.shared.query({
      '@type': 'createPrivateChat',
      'user_id': userId,
      'force': false,
    });
    await _openChat(context, nav, chat.int64('id'));
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> _openPublicChat(
  BuildContext context,
  NavigatorState nav,
  String username, {
  int? initialMessageId,
  int? forumTopicHint,
  String draftText = '',
  _LinkOpenTransaction? transaction,
  VoidCallback? onUsernameNotFound,
}) async {
  try {
    final normalizedUsername = TelegramLinkParser.normalizeUsername(username);
    if (normalizedUsername == null) return false;
    final chatId = await _resolvePublicChatId(normalizedUsername);
    if (transaction != null && !transaction.isCurrent) return false;
    if (chatId != null && draftText.trim().isNotEmpty) {
      await _setChatDraft(chatId, {
        '@type': 'formattedText',
        'text': draftText.trim(),
      });
      if (transaction != null && !transaction.isCurrent) return false;
    }
    // 解析失败（用户名不存在 / 被限流 / 网络异常）：返回 false 让调用方
    // 明确提示并兜底，避免“打开聊天没反应”。
    if (chatId == null) return false;
    final messageId = await _resolveMessageIdForChat(chatId, initialMessageId);
    if (transaction != null && !transaction.isCurrent) return false;
    await _openChat(
      context, nav, chatId,
      initialMessageId: messageId,
      forumTopicHint: forumTopicHint,
      transaction: transaction,
    );
    return true;
  } catch (err) {
    if (isTelegramUsernameNotFoundError(err)) {
      TelegramLinkDiagnostics.bump('username_not_found');
      onUsernameNotFound?.call();
      return false;
    }
    if (isRateLimited(err) && context.mounted) {
      showToast(context, AppStringKeys.resourceOpenRateLimited);
    }
    return false;
  }
}

/// TDLib uses several equivalent errors depending on whether the input came
/// from a mention, a public URL, or an internal-link resolver.
bool isTelegramUsernameNotFoundError(Object error) {
  if (error is! TdError) return false;
  if (error.code != 400) return false;
  final message = error.message.trim().toUpperCase().replaceAll(' ', '_');
  return message == 'USERNAME_NOT_OCCUPIED' ||
      message == 'USERNAME_INVALID' ||
      message == 'CHAT_NOT_FOUND' ||
      message == 'USER_NOT_FOUND';
}

final Map<({int clientId, String username}), Future<int?>>
_publicChatResolveInFlight = {};

Future<int?> _resolvePublicChatId(String username) async {
  final client = TdClient.shared;
  final clientId = client.requestClientId;
  final key = (clientId: clientId, username: username.toLowerCase());

  final cached = client.cachedChatIdForUsername(username, clientId: clientId);
  if (cached != null) {
    try {
      final chat = await client.query({'@type': 'getChat', 'chat_id': cached});
      if (chat.int64('id') == cached) {
        TelegramLinkDiagnostics.bump('username_cache_hit');
        return cached;
      }
    } catch (_) {
      TelegramLinkDiagnostics.bump('username_cache_invalid');
      client.evictCachedChatIdForUsername(username, clientId: clientId);
    }
  }

  final existing = _publicChatResolveInFlight[key];
  if (existing != null) {
    TelegramLinkDiagnostics.bump('username_request_merged');
    return existing;
  }
  TelegramLinkDiagnostics.bump('username_search');
  final future = () async {
    final chat = await client.query({
      '@type': 'searchPublicChat',
      'username': username,
    });
    final chatId = chat.int64('id');
    if (chatId != null && chatId != 0) {
      client.cacheChatIdForUsername(username, chatId, clientId: clientId);
    }
    return chatId;
  }();
  _publicChatResolveInFlight[key] = future;
  try {
    return await future;
  } finally {
    if (identical(_publicChatResolveInFlight[key], future)) {
      _publicChatResolveInFlight.remove(key);
    }
  }
}

/// 打开故事（tg://story / tg://livestory）：解析发布者用户名 → 聊天 →
/// StoryViewerView。LiveStory 无具体 story_id，取该账号当前活跃故事。
Future<void> _openStory(
  BuildContext context,
  NavigatorState nav,
  String username, {
  int? storyId,
  int? albumId,
}) async {
  if (username.isEmpty) {
    if (context.mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
      );
    }
    return;
  }
  try {
    final client = TdClient.shared;
    final slot = client.activeSlot;
    final owner = client.requestClientId;
    final chatId = await _resolvePublicChatId(username);
    if (!client.isClientActiveForSlot(slot, owner) || !context.mounted) return;
    if (chatId == null || chatId == 0) {
      throw StateError('story poster resolve failed');
    }
    final resolvedChatId = chatId;
    List<int> ids;
    if (storyId != null && storyId > 0) {
      ids = [storyId];
    } else if (albumId != null) {
      final all = <int>{};
      while (client.isClientActiveForSlot(slot, owner) && context.mounted) {
        final page = await client.queryTo({
          '@type': 'getStoryAlbumStories',
          'chat_id': chatId,
          'story_album_id': albumId,
          'offset': all.length,
          'limit': 100,
        }, owner);
        final before = all.length;
        for (final s in page.objects('stories') ?? <TdObject>[]) {
          if (s.integer('id') case final id?) all.add(id);
        }
        if (before == all.length ||
            all.length >= (page.integer('total_count') ?? 0))
          break;
      }
      ids = all.toList();
    } else {
      final active = await TdClient.shared.query({
        '@type': 'getChatActiveStories',
        'chat_id': chatId,
      });
      ids = [
        for (final s
            in active.objects('stories') ?? const <Map<String, dynamic>>[])
          if (s.int64('id') != null) s.int64('id')!,
      ];
    }
    if (ids.isEmpty) {
      throw StateError('no story');
    }
    if (!client.isClientActiveForSlot(slot, owner) || !context.mounted) return;
    final windows = IndependentWindowCoordinator.instance;
    if (isDesktopPlatform && windows.isDesktopBackend) {
      final opened = await windows.openStories(
        context,
        StorySurfaceRequest(
          accountSlot: TdClient.shared.activeSlot,
          chatId: resolvedChatId,
          storyIds: ids,
        ),
      );
      if (!opened && context.mounted) {
        await NavoRouter.pushPage<void>(
          context,
          StoryViewerView(chatId: resolvedChatId, storyIds: ids),
        );
      }
    } else {
      await NavoRouter.pushPage<void>(
        context,
        StoryViewerView(chatId: resolvedChatId, storyIds: ids),
      );
    }
  } catch (_) {
    if (context.mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
      );
    }
  }
}

/// 通过链接把 Bot 加入群/频道（tg://resolve?domain=bot&startchannel…）：
/// 解析 bot → 选择目标聊天 → 官方同款权限弹窗 → 添加。
Future<void> _addBotToChannelFromLink(
  BuildContext context,
  NavigatorState nav,
  String botUsername, {
  BotAdminInvite? invite,
}) async {
  if (botUsername.isEmpty) return;
  try {
    final chatId = await _resolvePublicChatId(botUsername);
    if (chatId == null) throw StateError('bot resolve failed');
    final chat = await TdClient.shared.query({
      '@type': 'getChat',
      'chat_id': chatId,
    });
    final botUserId = chat.obj('type')?.int64('user_id');
    if (botUserId == null || botUserId == 0) {
      throw StateError('bot resolve failed');
    }
    if (!context.mounted) return;
    final picked = await NavoRouter.pushPage<ChatPickerResult>(
      context,
      ChatPickerView(
        title: AppStrings.t(AppStringKeys.peerProfileActionAddToGroupOrChannel),
        // 添加 Bot 不是转发：不显示转发选项，且只能选群/频道。
        alwaysReturnPickerResult: true,
        chatFilter: (c) => switch (invite?.kind) {
          BotAdminInviteKind.group => c.kind == ChatKind.group,
          BotAdminInviteKind.channel => c.kind == ChatKind.channel,
          null => c.kind == ChatKind.group || c.kind == ChatKind.channel,
        },
      ),
    );
    if (picked == null || !context.mounted) return;
    final added = await showBotPermissionSheet(
      context,
      botUserId: botUserId,
      botTitle: chat.str('title') ?? botUsername,
      chat: picked.chat,
      requestedRights: invite?.rights,
    );
    if (added == true && context.mounted) {
      if (invite?.kind == BotAdminInviteKind.group &&
          invite!.startParameter.isNotEmpty) {
        try {
          await TdClient.shared.query({
            '@type': 'sendBotStartMessage',
            'bot_user_id': botUserId,
            'chat_id': picked.chat.id,
            'parameter': invite.startParameter,
          });
        } catch (_) {
          if (context.mounted) {
            showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
          }
          return;
        }
      }
      if (context.mounted) showToast(context, AppStringKeys.botPermAdded);
    }
  } catch (_) {
    if (context.mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.linkHandlerUnsupportedTelegramLink),
      );
    }
  }
}

Future<void> _openBotStart(
  BuildContext context,
  NavigatorState nav,
  Map<String, dynamic> type,
) async {
  final username = type.str('bot_username') ?? '';
  if (username.isEmpty) return;
  try {
    final chatId = await _resolvePublicChatId(username);
    if (chatId == null) throw StateError('bot resolve failed');
    final chat = await TdClient.shared.query({
      '@type': 'getChat',
      'chat_id': chatId,
    });
    final botUserId = chat.obj('type')?.int64('user_id');
    final parameter = type.str('start_parameter') ?? '';
    final autostart = type.boolean('autostart') ?? false;
    // Always send start when a payload is present so affiliate/invite params
    // are not dropped when TDLib reports autostart=false.
    if ((autostart || parameter.isNotEmpty) && botUserId != null) {
      await TdClient.shared.query({
        '@type': 'sendBotStartMessage',
        'bot_user_id': botUserId,
        'chat_id': chatId,
        'parameter': parameter,
      });
    }
    await _openChat(context, nav, chatId);
  } catch (err) {
    if (isRateLimited(err) && context.mounted) {
      showToast(context, AppStringKeys.resourceOpenRateLimited);
    }
  }
}

Future<void> _openBotStartInGroup(
  BuildContext context,
  NavigatorState nav,
  Map<String, dynamic> type,
) async {
  final username = type.str('bot_username') ?? '';
  if (username.isEmpty) return;
  int? botUserId;
  try {
    final chatId = await _resolvePublicChatId(username);
    if (chatId == null) throw StateError('bot resolve failed');
    final botChat = await TdClient.shared.query({
      '@type': 'getChat',
      'chat_id': chatId,
    });
    botUserId = botChat.obj('type')?.int64('user_id');
  } catch (err) {
    if (isRateLimited(err) && context.mounted) {
      showToast(context, AppStringKeys.resourceOpenRateLimited);
    }
  }
  if (botUserId == null || !context.mounted) return;
  final picked = await NavoRouter.pushPage<ChatSummary>(
    context,
    const ChatPickerView(),
  );
  if (picked == null) return;
  final parameter = type.str('start_parameter') ?? '';
  if (parameter.isNotEmpty) {
    await TdClient.shared.query({
      '@type': 'sendBotStartMessage',
      'bot_user_id': botUserId,
      'chat_id': picked.id,
      'parameter': parameter,
    });
  } else {
    await TdClient.shared.query({
      '@type': 'sendMessage',
      'chat_id': picked.id,
      'input_message_content': {
        '@type': 'inputMessageText',
        'text': {'@type': 'formattedText', 'text': '/start@$username'},
      },
    });
  }
  await _openChat(context, nav, picked.id);
}

Future<void> _shareDraft(
  BuildContext context,
  NavigatorState nav,
  Map<String, dynamic> type,
) async {
  final text = type.obj('text');
  final plain = text?.str('text') ?? '';
  if (plain.trim().isEmpty || !context.mounted) return;
  final picked = await NavoRouter.pushPage<ChatSummary>(
    context,
    const ChatPickerView(title: AppStringKeys.topicChatShare),
  );
  if (picked == null) return;
  await _setChatDraft(picked.id, text!);
  await _openChat(context, nav, picked.id);
}

Future<void> _setChatDraft(
  int chatId,
  Map<String, dynamic> formattedText, {
  int messageThreadId = 0,
}) async {
  final topicId = TDParse.draftTopicId(messageThreadId);
  final text = formattedText.str('text') ?? '';
  final entities =
      formattedText.objects('entities') ?? const <Map<String, dynamic>>[];
  await TdClient.shared.query({
    '@type': 'setChatDraftMessage',
    'chat_id': chatId,
    if (topicId != null) 'topic_id': topicId,
    'draft_message': TDParse.draftMessagePayload(
      text: text,
      entities: entities,
    ),
  });
}

Future<void> _openSavedMessages(
  BuildContext context,
  NavigatorState nav,
) async {
  final option = await TdClient.shared.query({
    '@type': 'getOption',
    'name': 'my_id',
  });
  final userId = option.int64('value');
  if (userId == null) return;
  final chat = await TdClient.shared.query({
    '@type': 'createPrivateChat',
    'user_id': userId,
    'force': false,
  });
  await _openChat(context, nav, chat.int64('id'));
}

Future<void> _openStickerSet(
  BuildContext context,
  NavigatorState nav,
  String name, {
  StickerPreviewSender? onSendSticker,
}) async {
  if (name.trim().isEmpty) return;
  final set = await TdClient.shared.query({
    '@type': 'searchStickerSet',
    'name': name.trim(),
    'ignore_cache': false,
  });
  final setId = set.int64('id');
  if (setId == null || !nav.mounted) return;
  if (context.mounted) {
    unawaited(
      openStickerSetDetail(context, setId, onSendSticker: onSendSticker),
    );
  }
}

Future<void> _openBusinessChat(
  BuildContext context,
  NavigatorState nav,
  String linkName,
) async {
  if (linkName.trim().isEmpty) return;
  final info = await TdClient.shared.query({
    '@type': 'getBusinessChatLinkInfo',
    'link_name': linkName.trim(),
  });
  final chatId = info.int64('chat_id');
  final draft = info.obj('message') ?? info.obj('text');
  if (chatId == null) return;
  if (draft != null && (draft.str('text') ?? '').trim().isNotEmpty) {
    await _setChatDraft(chatId, draft);
  }
  await _openChat(context, nav, chatId);
}

Future<void> _confirmQrAuthentication(BuildContext context, String link) async {
  final ok = await confirmDialog(
    context,
    title: AppStrings.t(AppStringKeys.loginQrCodeTitle),
    message: AppStrings.t(AppStringKeys.linkHandlerQrLoginWarning),
    confirmText: AppStrings.t(AppStringKeys.confirmOk),
  );
  if (!ok) return;
  await TdClient.shared.query({
    '@type': 'confirmQrCodeAuthentication',
    'link': link,
  });
}

Future<void> _showDeepLinkInfo(String link) async {
  try {
    await TdClient.shared.query({'@type': 'getDeepLinkInfo', 'link': link});
  } catch (_) {}
}

Future<int?> _resolveMessageIdForChat(int chatId, int? postOrId) async {
  if (postOrId == null) return null;
  try {
    final chat = await TdClient.shared.query({
      '@type': 'getChat',
      'chat_id': chatId,
    });
    if (chat.obj('type')?.type == 'chatTypeSupergroup') {
      return postOrId << 20;
    }
  } catch (_) {
    // Prefer the channel post form when we cannot inspect the chat — public
    // t.me/username/N links are always supergroup/channel posts.
    return postOrId << 20;
  }
  return postOrId;
}

Future<void> _openChat(
  BuildContext context,
  NavigatorState nav,
  int? chatId, {
  int? initialMessageId,
  int? threadId,
  int? forumTopicHint,
  _LinkOpenTransaction? transaction,
  Map<String, dynamic>? resolvedChat,
}) async {
  if (chatId == null || !TdClient.shared.isRequestClientActive) return;

  // Same chat already open → scroll in place (do not stack another ChatView).
  if (initialMessageId != null) {
    ChatMessageNavigationScope? scope;
    if (context.mounted) {
      scope = ChatMessageNavigationScope.maybeOf(context);
    }
    // Link taps from overlays / rich text may sit outside the ChatView inherit
    // tree — fall back to the navigator context that still hosts the chat.
    if (scope == null && nav.mounted) {
      scope = ChatMessageNavigationScope.maybeOf(nav.context);
    }
    if (scope != null && scope.matches(chatId, threadId ?? forumTopicHint)) {
      await scope.scrollToMessage(initialMessageId);
      return;
    }
  }

  var title = '';
  ChatSummary? summary;
  try {
    final chat = resolvedChat ??
        await TdClient.shared.query({
          '@type': 'getChat',
          'chat_id': chatId,
        });
    if (!TdClient.shared.isRequestClientActive) return;
    title = chat.str('title') ?? '';
    summary = TDParse.chat(chat);
  } catch (_) {}

  if (!TdClient.shared.isRequestClientActive ||
      (transaction != null && !transaction.isCurrent)) return;
  final topic = threadId ?? (summary?.isForum == true ? forumTopicHint : null);
  if (context.mounted) {
    NavoRouter.openChatRequest(
      context,
      ChatOpenRequest(
        chatId: chatId,
        title: title,
        targetMessageId: initialMessageId,
        threadId: topic,
        chat: summary,
        source: ChatOpenSource.link,
      ),
    );
    return;
  }

  NavoRouter.openChatGlobally(
    NavoChatTarget(
      chatId: chatId,
      title: title,
      messageId: initialMessageId,
      threadId: topic,
      seedMessage: summary?.lastChatMessage,
      chat: summary,
    ),
  );
}

Future<void> _joinInvite(
  BuildContext context,
  NavigatorState nav,
  String url,
) async {
  await joinChatInviteWithConfirmation(context, url, navigator: nav);
}

/// Uses the same Telegram invite preview and confirmation flow everywhere in
/// Navo. Callers such as Community Passport can keep the user on their current
/// task after joining by setting [openAfterJoin] to false.
Future<bool> joinChatInviteWithConfirmation(
  BuildContext context,
  String url, {
  bool openAfterJoin = true,
  bool propagateJoinErrors = false,
  NavigatorState? navigator,
  int? expectedChatId,
  int? scopedClient,
  bool Function()? scopedCurrent,
  String? accountName,
}) async {
  final slot = TdClient.shared.activeSlot;
  if (scopedClient != null && (openAfterJoin || scopedCurrent?.call() != true)) {
    return false;
  }
  final clientId = scopedClient ?? TdClient.shared.requestClientId;
  final targetNavigator =
      navigator ??
      (openAfterJoin && context.mounted ? Navigator.of(context) : null);
  final generation = TdClient.shared.recoveryGeneration;
  bool current() =>
      generation == TdClient.shared.recoveryGeneration &&
      (scopedClient == null
          ? TdClient.shared.isClientActiveForSlot(slot, clientId)
          : scopedCurrent?.call() == true);
  final ({String url, Map<String, dynamic> info}) checked;
  try {
    checked = await checkInvite(
      url,
      (request) => TdClient.shared.queryTo(request, clientId),
    );
  } catch (error) {
    if (propagateJoinErrors) rethrow;
    if (current() && context.mounted) {
      showToast(context, inviteJoinNotice(error));
    }
    return false;
  }
  if (!current()) return false;
  final info = checked.info;
  final existing = info.int64('chat_id') ?? 0;
  if (existing != 0 && expectedChatId != null && expectedChatId != existing) {
    return false;
  }
  if (existing != 0 && openAfterJoin) {
    if (targetNavigator == null || !context.mounted) return false;
    InvitePreviews.shared.remember(
      inviteScope(slot, clientId, existing),
      checked.url,
      approval: info.boolean('creates_join_request') ?? false,
    );
    await _openChat(context, targetNavigator, existing);
    return true;
  }
  if (!context.mounted) return false;
  final title =
      info.str('title') ?? AppStrings.t(AppStringKeys.linkHandlerGroupLabel);
  final ok = await confirmDialog(
    context,
    title:
        (accountName == null ? '' : '$accountName · ') +
        AppStrings.t(AppStringKeys.linkHandlerJoin),
    message: AppStrings.t(AppStringKeys.linkHandlerJoinNamedGroupQuestion, {
      'value1': title,
    }),
    confirmText: AppStrings.t(AppStringKeys.linkHandlerJoin),
  );
  if (!ok || !current()) {
    return false;
  }
  try {
    final chat = await TdClient.shared.queryTo({
      '@type': 'joinChatByInviteLink',
      'invite_link': checked.url,
    }, clientId);
    if (!current()) return false;
    if (openAfterJoin && targetNavigator != null && context.mounted) {
      await _openChat(context, targetNavigator, chat.int64('id'));
    }
    return true;
  } catch (error) {
    if (propagateJoinErrors) rethrow;
    if (context.mounted && current()) {
      showToast(context, inviteJoinNotice(error));
    }
    return false;
  }
}

Future<void> _joinFolderInvite(BuildContext context, String url) async {
  final info = await TdClient.shared.query({
    '@type': 'checkChatFolderInviteLink',
    'invite_link': url,
  });
  if (!context.mounted) return;
  final slot = TdClient.shared.activeSlot;
  final clientId = TdClient.shared.clientId(slot);
  if (clientId == null || clientId == 0) return;
  await showChatFolderInviteSheet(
    context,
    inviteLink: url,
    info: info,
    accountSlot: slot,
    clientId: clientId,
    recoveryGeneration: TdClient.shared.recoveryGeneration,
  );
}

/// Preview-and-confirm a shared [ThemePack], then apply it.
Future<void> applyThemePackFromLink(
  BuildContext context,
  ThemePack pack,
) async {
  final ok = await showThemePackApplyPreview(context, pack);
  if (!ok || !context.mounted) return;
  final theme = context.read<ThemeController>();
  final icons = context.read<AppIconController>();
  await pack.apply(theme, appIcons: icons);
  if (context.mounted) {
    showToast(context, AppStringKeys.themePackApplied);
  }
}

Future<void> _openBackgroundLink(
  BuildContext context,
  String backgroundName,
) async {
  if (backgroundName.isEmpty) {
    showToast(context, AppStringKeys.wallpaperImportFailed);
    return;
  }
  try {
    final bg = await BackgroundStore.search(backgroundName);
    if (bg == null) {
      if (context.mounted) {
        showToast(context, AppStringKeys.wallpaperImportFailed);
      }
      return;
    }
    if (!context.mounted) return;
    final thumb = await BackgroundStore.resolveThumbnailPath(bg);
    if (!context.mounted) return;
    final decision = await showWallpaperApplyPreview(
      context,
      background: bg,
      imagePath: thumb,
    );
    if (decision == null || !context.mounted) return;
    final theme = context.read<ThemeController>();
    final forDark = Theme.of(context).brightness == Brightness.dark;
    TdBackground applied = bg;
    try {
      applied = await BackgroundStore.setDefault(
        bg,
        forDarkTheme: forDark,
        blur: decision.blur,
      );
    } catch (_) {
      // Fall through to local apply.
    }
    await theme.useTdBackground(applied, blur: decision.blur);
    if (context.mounted) {
      showToast(context, AppStringKeys.wallpaperApplied);
    }
  } catch (_) {
    if (context.mounted) {
      showToast(context, AppStringKeys.wallpaperImportFailed);
    }
  }
}

/// Returns a safe HTTP(S) target for the ordinary in-app browser path.
/// Telegram usernames/deep links are classified before this function runs.
Uri? normalizeOrdinaryWebUri(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;
  final parsed = Uri.tryParse(value);
  if (parsed == null) return null;
  if (!parsed.hasScheme) {
    value = 'https://$value';
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  return uri;
}

Future<bool> _openInAppBrowser(Uri uri) async {
  // Custom Tabs / SFSafariViewController keeps the page inside the app and
  // provides familiar security and cookie handling. Some desktop launchers do
  // not implement browser-view mode, so retain an embedded-WebView attempt and
  // finally the platform default as a compatibility fallback.
  for (final mode in const [
    LaunchMode.inAppBrowserView,
    LaunchMode.inAppWebView,
    LaunchMode.platformDefault,
  ]) {
    try {
      if (await launchUrl(
        uri,
        mode: mode,
        browserConfiguration: const BrowserConfiguration(showTitle: true),
      )) {
        return true;
      }
    } catch (_) {}
  }
  return false;
}

Future<bool> _openExternalProtocol(String url) async {
  var u = url;
  if (!u.contains('://') && !u.startsWith('tg:')) u = 'https://$u';
  final uri = Uri.tryParse(u);
  if (uri == null) return false;
  // Telegram and non-web schemes may need another installed application. Do
  // not gate on canLaunchUrl(): Android package visibility can return false
  // even though the destination application can handle the link.
  for (final mode in const [
    LaunchMode.externalApplication,
    LaunchMode.platformDefault,
  ]) {
    try {
      if (await launchUrl(uri, mode: mode)) return true;
    } catch (_) {}
  }
  return false;
}
