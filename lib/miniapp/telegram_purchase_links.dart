import 'package:flutter/material.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../components/toast.dart';
import '../gift/stars_balance.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'mini_app_checkout.dart';
import 'telegram_invoice_checkout.dart';

/// Price and quantity are always derived from the same server offer. The
/// requested balance on a link is informational and must never set a price.
TdObject? purchasePurpose(TdObject offer, {int? recipient}) {
  final currency = offer.str('currency') ?? '';
  final amount = offer.int64('amount') ?? 0;
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
      currency == 'XTR' ||
      amount <= 0) {
    return null;
  }
  if (recipient != null) {
    final months = offer.integer('month_count') ?? 0;
    if (recipient <= 0 ||
        months <= 0 ||
        offer.type != 'premiumGiftPaymentOption') {
      return null;
    }
    return {
      '@type': 'telegramPaymentPurposePremiumGift',
      'user_id': recipient,
      'month_count': months,
      'currency': currency,
      'amount': amount,
    };
  }
  final stars = offer.int64('star_count') ?? 0;
  if (stars <= 0 || offer.type != 'starPaymentOption') return null;
  return {
    '@type': 'telegramPaymentPurposeStars',
    'currency': currency,
    'amount': amount,
    'star_count': stars,
    'chat_id': 0,
  };
}

Future<void> openTelegramPurchaseLink(
  BuildContext context,
  TdObject link,
  int clientId,
  bool Function() current,
) async {
  final client = TdClient.shared;
  bool active() =>
      context.mounted &&
      current() &&
      !AppLockController.shared.locked &&
      !AppLockController.shared.decoyMode;
  Future<TdObject> query(TdObject request) async {
    if (!active()) throw StateError('Stale purchase');
    final reply = await client.queryTo(request, clientId);
    if (!active()) throw StateError('Stale purchase');
    return reply;
  }

  final premium = link.type == 'internalLinkTypePremiumGiftPurchase';
  if (!active()) return;
  if (!telegramDirectInvoiceSupported) {
    showToast(context, AppStringKeys.navoStoreUnavailable);
    return;
  }
  try {
    int? recipient;
    var title = 'Telegram Stars';
    if (premium) {
      final available = await query({
        '@type': 'getOption',
        'name': 'is_premium_available',
      });
      if (available['value'] != true) throw const FormatException();
      if (!context.mounted) return;
      final user = await NavoRouter.pushPage<ChatSummary>(
        context,
        ChatPickerView(
          title: 'Telegram Premium',
          chatFilter: (c) =>
              c.kind == ChatKind.privateChat && !c.isSavedMessages,
        ),
      );
      if (user == null || !active()) return;
      final chat = await query({'@type': 'getChat', 'chat_id': user.id});
      if (chat.obj('type')?.type != 'chatTypePrivate') {
        throw const FormatException();
      }
      recipient = chat.obj('type')!.int64('user_id')!;
      final target = await query({'@type': 'getUser', 'user_id': recipient});
      final me = await query({'@type': 'getMe'});
      if (target.obj('type')?.type != 'userTypeRegular' ||
          target.int64('id') != recipient ||
          me.int64('id') == recipient) {
        throw const FormatException();
      }
      title = 'Telegram Premium · ${chat.str("title")}';
    } else {
      final config = await query({'@type': 'getApplicationConfig'});
      if (config.type != 'jsonValueObject' ||
          config
              .objects('members')!
              .any(
                (e) =>
                    e.str('key') == 'stars_purchase_blocked' &&
                    e.obj('value')?['value'] == true,
              )) {
        throw const FormatException();
      }
      await StarsBalance.shared.refresh(userInitiated: true);
      if (!active()) return;
      final balance = StarsBalance.shared;
      final requested = link.int64('star_count') ?? 0;
      if (balance.isKnown) title += ' · ⭐ ${balance.starCount}';
      if (requested > 0) title += ' / $requested';
    }
    final catalog = await query(
      premium
          ? {'@type': 'getPremiumGiftPaymentOptions'}
          : {'@type': 'getStarPaymentOptions'},
    );
    final offers = (catalog.objects('options') ?? <TdObject>[])
        .map((o) => purchasePurpose(o, recipient: recipient))
        .whereType<TdObject>()
        .toList();
    if (offers.isEmpty) throw const FormatException();
    if (!context.mounted) return;
    final chosen = await showDialog<TdObject>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final offer in offers)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    premium
                        ? AppStrings.t(AppStringKeys.navoMonths, {
                            'value1': offer['month_count'],
                          })
                        : '⭐ ${offer['star_count']}',
                  ),
                  trailing: Text(
                    miniAppPrice({
                      'invoice': {
                        'currency': offer['currency'],
                        'price_parts': [
                          {'amount': offer['amount']},
                        ],
                      },
                    }),
                  ),
                  onTap: () => Navigator.pop(ctx, offer),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
        ],
      ),
    );
    if (chosen == null || !active() || !context.mounted) return;
    final success = await openTelegramInvoiceCheckout(
      context,
      inputInvoice: {'@type': 'inputInvoiceTelegram', 'purpose': chosen},
      clientId: clientId,
    );
    if (success == true && active() && !premium) {
      await StarsBalance.shared.refresh(userInitiated: true);
    }
  } catch (_) {
    if (active() && context.mounted) {
      showToast(context, AppStringKeys.navoStoreUnavailable);
    }
  }
}
