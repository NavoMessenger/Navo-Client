import 'package:flutter/material.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../chat/custom_emoji.dart';
import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../giveaway/giveaway_orders.dart';
import '../giveaway/giveaway_service.dart';
import '../l10n/app_localizations.dart';
import '../miniapp/telegram_invoice_checkout.dart';
import '../moments/story_composer.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';
import 'boost_actions.dart';

Future<T?> _choices<T>(
  BuildContext context,
  String title,
  List<T> values,
  Widget Function(T) label,
) => showGlassModalPanel<T>(
  context: context,
  maxWidth: 520,
  heightFraction: .64,
  builder: (ctx) => SafeArea(
    child: ListView.builder(
      itemCount: values.length + 1,
      itemBuilder: (_, i) => i == 0
          ? ListTile(
              title: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
            )
          : ListTile(
              title: label(values[i - 1]),
              onTap: () => Navigator.of(ctx).pop(values[i - 1]),
            ),
    ),
  ),
);

Future<void> chooseBoostGift(
  BuildContext context,
  GiveawaySession session,
  int host,
) async {
  final admin = GiveawayAdmin(
    session,
    host,
    direct: telegramDirectInvoiceSupported,
  );
  final me = await session.me();
  final chat = await session.chat(host, adminId: me);
  if (!(await admin.purchaseAccess()).premium)
    throw const GiveawayPermissionError();
  final offers = (await admin.catalog(
    stars: false,
  )).where((o) => o.months > 0 && o.currency != 'XTR' && !o.isPrepaid).toList();
  if (offers.isEmpty) throw const GiveawayUnavailable();
  if (!context.mounted || !session.current()) return;
  final title = AppStrings.t(AppStringKeys.boostDirectGift);
  final l = AppLocalizations.of(context);
  final quote = await _choices(
    context,
    title,
    offers,
    (o) => Text('${o.prize(l)} · ${o.price}'),
  );
  if (quote == null || !context.mounted || !session.current()) return;
  final ids = await NavoRouter.pushPage<Set<int>>(
    context,
    ChatPickerView(
      title: l.t(AppStringKeys.boostGiftSelect, {'value1': quote.winners}),
      initiallySelected: const <int>{},
      maxSelection: quote.winners,
      exactSelection: true,
      chatFilter: (chat) =>
          chat.kind == ChatKind.privateChat &&
          !chat.peerIsDeleted &&
          chat.id != me,
    ),
  );
  if (ids == null || !session.current() || !context.mounted) return;
  final invoice = boostGiftInvoice(host, quote, ids.toList());
  final names = <String>[];
  for (final id in ids) {
    final user = await session.ask({'@type': 'getUser', 'user_id': id});
    if (user.int64('id') != id ||
        user.obj('type')?.type != 'userTypeRegular' ||
        id == me)
      throw const FormatException();
    names.add('${TDParse.userName(user)} · $id');
  }
  final count = (await session.ask({
    '@type': 'getOption',
    'name': 'giveaway_boost_count_per_premium',
  })).integer('value');
  if (!context.mounted || !session.current()) return;
  final ok = await confirmDialog(
    context,
    title: title,
    message: [
      chat.name,
      if (count != null && count > 0)
        l.t(AppStringKeys.boostCountOfTotal, {'value1': count * ids.length}),
      '',
      ...names,
      '',
      '${quote.prize(l)} · ${quote.price}',
    ].join('\n'),
    confirmText: quote.price,
  );
  if (!ok || !context.mounted || !session.current()) return;
  Future<void> validate() async {
    if (!session.current() ||
        (await session.chat(host, adminId: me)).name != chat.name ||
        !(await admin.purchaseAccess()).premium ||
        !(await admin.catalog(stars: false)).any(quote.matches))
      throw const GiveawayUnavailable();
  }

  await validate();
  if (!context.mounted || !session.current()) return;
  await openTelegramInvoiceCheckout(
    context,
    inputInvoice: invoice,
    clientId: session.clientId,
    validateBeforeSubmit: validate,
  );
}

typedef _State = ({int id, bool channel, TdObject group, TdObject? full});
Future<void> manageBoostPerk(
  BuildContext context,
  GiveawaySession session,
  int chatId,
  BoostAction action,
) async {
  final ask = session.ask;
  final title = AppStrings.t(action.label);
  Future<_State> read() async {
    final chat = await ask({'@type': 'getChat', 'chat_id': chatId});
    final type = chat.obj('type')!;
    final id = type.int64('supergroup_id')!;
    final channel = type.boolean('is_channel')!;
    final group = await ask({'@type': 'getSupergroup', 'supergroup_id': id});
    final status = await ask({
      '@type': 'getChatBoostStatus',
      'chat_id': chatId,
    });
    final features = await ask({
      '@type': 'getChatBoostLevelFeatures',
      'is_channel': channel,
      'level': status.integer('level')!,
    });
    if (chat.int64('id') != chatId ||
        group.int64('id') != id ||
        !boostActions(group.obj('status'), features, channel).contains(action))
      throw const GiveawayPermissionError();
    final full =
        action == BoostAction.sponsored || action == BoostAction.emojiSet
        ? await ask({'@type': 'getSupergroupFullInfo', 'supergroup_id': id})
        : null;
    return (id: id, channel: channel, group: group, full: full);
  }

  final state = await read();
  if (!context.mounted || !session.current()) return;
  final id = state.id;
  late TdObject mutation;
  switch (action) {
    case BoostAction.story:
      await openStoryComposer(context, posterChatId: chatId);
      return;
    case BoostAction.status:
      final choices = await Future.wait([
        ask({'@type': 'getThemedChatEmojiStatuses'}),
        ask({'@type': 'getDefaultChatEmojiStatuses'}),
        ask({'@type': 'getDisallowedChatEmojiStatuses'}),
      ]);
      final allowed = {
        for (final group in choices.take(2))
          ...group.int64Array('custom_emoji_ids')!,
      }..removeAll(choices.last.int64Array('custom_emoji_ids')!);
      if (!context.mounted || !session.current()) return;
      final selected = await showGlassModalPanel<int>(
        context: context,
        maxWidth: 440,
        heightFraction: .54,
        builder: (ctx) => SafeArea(
          child: Column(
            children: [
              ListTile(
                title: Text(title),
                trailing: TextButton(
                  onPressed: () => Navigator.pop(ctx, 0),
                  child: Text(AppStrings.t(AppStringKeys.chatInfoRemove)),
                ),
              ),
              Expanded(
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 64,
                  ),
                  itemCount: allowed.length,
                  itemBuilder: (_, index) {
                    final emoji = allowed.elementAt(index);
                    return IconButton(
                      onPressed: () => Navigator.pop(ctx, emoji),
                      icon: CustomEmojiView(id: emoji, size: 32, loop: false),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
      if (selected == null) return;
      mutation = {
        '@type': 'setChatEmojiStatus',
        'chat_id': chatId,
        'emoji_status': selected == 0
            ? null
            : {
                '@type': 'emojiStatus',
                'type': {
                  '@type': 'emojiStatusTypeCustomEmoji',
                  'custom_emoji_id': '$selected',
                },
                'expiration_date': 0,
              },
      };
    case BoostAction.emojiSet:
      final installed = await ask({
        '@type': 'getInstalledStickerSets',
        'sticker_type': {'@type': 'stickerTypeCustomEmoji'},
      });
      final sets = {
        for (final pack in installed.objects('sets')!)
          if (pack.int64('id') != null)
            pack.int64('id')!: pack.str('title') ?? pack.str('name') ?? '',
      };
      final current = state.full!.int64('custom_emoji_sticker_set_id') ?? 0;
      if (current != 0) sets[0] = AppStrings.t(AppStringKeys.chatInfoRemove);
      if (!context.mounted || !session.current()) return;
      if (sets.isEmpty) {
        showToast(context, AppStringKeys.boostNeedEmojiSet);
        return;
      }
      final chosen = await _choices(
        context,
        title,
        sets.keys.toList(),
        (key) => Text('${current == key ? "✓ " : ""}${sets[key]}'),
      );
      if (chosen == null || chosen == current) return;
      mutation = {
        '@type': 'setSupergroupCustomEmojiStickerSet',
        'supergroup_id': id,
        'custom_emoji_sticker_set_id': '$chosen',
      };
    case BoostAction.translation:
    case BoostAction.sponsored:
      final translation = action == BoostAction.translation;
      final enabled = translation
          ? state.group.boolean('has_automatic_translation')!
          : !state.full!.boolean('can_have_sponsored_messages')!;
      final label = AppStrings.t(
        enabled ? AppStringKeys.navoDisable : AppStringKeys.navoEnable,
      );
      if (!await confirmDialog(
        context,
        title: title,
        message: AppStrings.t(
          enabled
              ? AppStringKeys.privacyEnabled
              : AppStringKeys.privacyDisabled,
        ),
        confirmText: label,
      ))
        return;
      mutation = translation
          ? {
              '@type': 'toggleSupergroupHasAutomaticTranslation',
              'supergroup_id': id,
              'has_automatic_translation': !enabled,
            }
          : {
              '@type': 'toggleSupergroupCanHaveSponsoredMessages',
              'supergroup_id': id,
              'can_have_sponsored_messages': enabled,
            };
  }
  if (!context.mounted || !session.current()) return;
  final fresh = await read();
  if (!context.mounted || !session.current()) return;
  if (fresh.id != id ||
      fresh.channel != state.channel ||
      fresh.group['has_automatic_translation'] !=
          state.group['has_automatic_translation'] ||
      fresh.full?['can_have_sponsored_messages'] !=
          state.full?['can_have_sponsored_messages'] ||
      fresh.full?['custom_emoji_sticker_set_id'] !=
          state.full?['custom_emoji_sticker_set_id'])
    throw const GiveawayUnavailable();
  final result = await ask(mutation);
  if (result.type != 'ok') throw const GiveawayUnavailable();
  if (context.mounted && session.current())
    showToast(context, AppStringKeys.chatDeleteActionsDone);
}
