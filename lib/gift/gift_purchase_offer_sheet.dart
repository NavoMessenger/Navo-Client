import 'package:flutter/material.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'gift_purchase_offer.dart';

Future<void> openGiftPurchaseOffer(
  BuildContext context, {
  required Map<String, dynamic> gift,
  required String ownerName,
}) => showGlassSheet<void>(
  context: context,
  builder: (_) => GiftPurchaseOfferSheet(gift: gift, ownerName: ownerName),
);

class GiftPurchaseOfferSheet extends StatefulWidget {
  const GiftPurchaseOfferSheet({
    super.key,
    required this.gift,
    required this.ownerName,
    this.query,
  });
  final Map<String, dynamic> gift;
  final String ownerName;
  final GiftOfferQuery? query;
  @override
  State<GiftPurchaseOfferSheet> createState() => _GiftPurchaseOfferSheetState();
}

class _GiftPurchaseOfferSheetState extends State<GiftPurchaseOfferSheet> {
  final _amount = TextEditingController();
  final _form = GlobalKey<FormState>();
  late final GiftOfferService _service;
  late final int _client;
  bool _ton = false, _busy = false;
  int _duration = 86400;
  bool get _current =>
      mounted &&
      (widget.query != null || TdClient.shared.requestClientId == _client);
  String t(String key, [Map<String, Object?> args = const {}]) =>
      context.l10n.t(key, args);
  String get _ownerLabel => widget.ownerName.trim().isNotEmpty
      ? widget.ownerName
      : '${widget.gift.obj('owner_id')?.integer('user_id') ?? widget.gift.obj('owner_id')?.integer('chat_id') ?? '—'}';
  String get _title =>
      '${widget.gift.str('title') ?? ''} #${widget.gift.integer('number') ?? 0}';

  @override
  void initState() {
    super.initState();
    _client = TdClient.shared.requestClientId;
    _service = GiftOfferService(
      widget.query ??
          (request) => TdClient.shared.queryTo(request, _client, refresh: true),
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || !_current || !_form.currentState!.validate()) return;
    final price = GiftOfferPrice.fromInput(_amount.text, ton: _ton)!;
    final duration = _duration;
    setState(() => _busy = true);
    try {
      // Refresh eligibility and ownership before asking for the final payment.
      final gift = await _service.query({
        '@type': 'getUpgradedGift',
        'name': widget.gift.str('name'),
      });
      final owner = gift.obj('owner_id');
      final original = widget.gift.obj('owner_id');
      if (gift.boolean('can_send_purchase_offer') != true ||
          owner == null ||
          original == null ||
          owner.type != original.type ||
          owner.integer('user_id') != original.integer('user_id') ||
          owner.integer('chat_id') != original.integer('chat_id')) {
        throw StateError('GIFT_CHANGED');
      }
      final max = await _service.option(
        price.ton
            ? 'gift_resale_toncoin_cent_count_max'
            : 'gift_resale_star_count_max',
      );
      if (price.amount > max) {
        if (mounted && _current) {
          showToast(
            context,
            t('giftOfferMaximum', {
              'price': GiftOfferPrice(max, ton: price.ton).label,
            }),
          );
        }
        return;
      }
      var fee = 0;
      if (owner.type == 'messageSenderUser') {
        final user = await _service.query({
          '@type': 'getUserFullInfo',
          'user_id': owner.integer('user_id'),
        });
        fee = user.integer('outgoing_paid_message_star_count') ?? 0;
      }
      if (!mounted || !_current) return;
      final confirmed = await confirmDialog(
        context,
        title: t('giftOfferConfirmTitle'),
        message:
            '${t('giftOfferConfirmSend', {'user': _ownerLabel, 'gift': _title, 'price': price.label})}\n\n${t('giftOfferDuration')}: ${t('giftOfferDurationHours', {'hours': duration ~/ 3600})}${fee > 0 ? '\n${t('giftOfferMessageFee', {'price': GiftOfferPrice(fee).label})}' : ''}\n\n${t('giftOfferRefund')}',
        confirmText: t('giftOfferPay', {
          'price': price.ton
              ? '${price.label}${fee > 0 ? ' + ${GiftOfferPrice(fee).label}' : ''}'
              : GiftOfferPrice(price.amount + fee).label,
        }),
      );
      if (!confirmed || !_current) return;
      await _service.send(
        owner: owner,
        name: gift.str('name') ?? '',
        price: price,
        duration: duration,
        paidStars: fee,
      );
      if (!mounted || !_current) return;
      showToast(context, t('giftOfferSent'));
      Navigator.pop(context);
    } catch (_) {
      if (mounted && _current) showToast(context, t('giftOfferFailed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('giftOfferTitle'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          Text(t('giftOfferChooseAmount', {'gift': _title})),
          const SizedBox(height: 16),
          DropdownButtonFormField<bool>(
            initialValue: _ton,
            decoration: InputDecoration(labelText: t('giftOfferCurrency')),
            items: const [
              DropdownMenuItem(value: false, child: Text('Telegram Stars')),
              DropdownMenuItem(value: true, child: Text('TON')),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _ton = value ?? false;
                    _amount.clear();
                  }),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _amount,
            enabled: !_busy,
            keyboardType: TextInputType.numberWithOptions(decimal: _ton),
            decoration: InputDecoration(
              labelText: t('giftOfferAmount'),
              suffixText: _ton ? 'TON' : '★',
            ),
            validator: (value) =>
                GiftOfferPrice.fromInput(value ?? '', ton: _ton) == null
                ? t('giftOfferInvalidAmount')
                : null,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            initialValue: _duration,
            decoration: InputDecoration(labelText: t('giftOfferDuration')),
            items: [
              for (final duration in GiftOfferService.durations)
                DropdownMenuItem(
                  value: duration,
                  child: Text(
                    t('giftOfferDurationHours', {'hours': duration ~/ 3600}),
                  ),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() => _duration = value ?? 86400),
          ),
          const SizedBox(height: 12),
          Text(t('giftOfferRefund')),
          const SizedBox(height: 20),
          NavoGlassButton(
            prominent: true,
            label: t('giftOfferTitle'),
            onPressed: _busy ? null : _send,
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: NavoBusyIndicator()),
            ),
        ],
      ),
    ),
  );
}
