import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/service_message_style.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/service_message_event.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'gift_models.dart';
import 'gift_purchase_offer.dart';
import 'gift_sticker_view.dart';
import 'upgraded_gift_detail_view.dart';

class GiftPurchaseOfferCard extends StatefulWidget {
  const GiftPurchaseOfferCard({
    super.key,
    required this.message,
    required this.event,
    required this.actor,
    this.active = true,
    this.query,
  });
  final ChatMessage message;
  final ServiceMessageEvent event;
  final String actor;
  final bool active;
  final GiftOfferQuery? query;
  @override
  State<GiftPurchaseOfferCard> createState() => _GiftPurchaseOfferCardState();
}

class _GiftPurchaseOfferCardState extends State<GiftPurchaseOfferCard> {
  late ServiceMessageEvent _event;
  late final int _client;
  late final GiftOfferService _service;
  StreamSubscription<Map<String, dynamic>>? _updates;
  Timer? _timer;
  bool _busy = false;
  int? _comparison;
  int _generation = 0;
  bool get _current =>
      mounted &&
      (widget.query != null || TdClient.shared.requestClientId == _client);
  GiftPurchaseOffer get _offer => GiftPurchaseOffer(_event);
  String t(String key, [Map<String, Object?> args = const {}]) =>
      context.l10n.t(key, args);

  @override
  void initState() {
    super.initState();
    _event = widget.event;
    _client = TdClient.shared.requestClientId;
    _service = GiftOfferService(
      widget.query ??
          (request) => TdClient.shared.queryTo(request, _client, refresh: true),
    );
    _updates = TdClient.shared.subscribe().listen((update) {
      if (!_current ||
          update['@type'] != 'updateMessageContent' ||
          update['message_id'] != widget.message.id ||
          update['chat_id'] != widget.message.chatId) {
        return;
      }
      final content = update['new_content'];
      if (content is Map<String, dynamic>) _apply(content);
    });
    _schedule();
    unawaited(_loadComparison());
  }

  Future<void> _loadComparison() async {
    final event = _event;
    try {
      final value = await _service.comparison(_offer);
      if (_current && identical(event, _event)) {
        setState(() => _comparison = value);
      }
    } catch (_) {
      /* An unavailable estimate must not invent a valuation. */
    }
  }

  String get _comparisonText => _comparison == null
      ? ''
      : t(_comparison! >= 0 ? 'giftOfferAboveValue' : 'giftOfferBelowValue', {
          'percent': _comparison!.abs(),
        });

  void _apply(Map<String, dynamic> content) {
    if (content['@type'] != 'messageUpgradedGiftPurchaseOffer' &&
        content['@type'] != 'messageUpgradedGiftPurchaseOfferRejected') {
      return;
    }
    setState(() {
      _event = ServiceMessageEvent.fromJson(content, null);
      _comparison = null;
    });
    _schedule();
    unawaited(_loadComparison());
  }

  void _schedule() {
    _timer?.cancel();
    final seconds =
        _offer.expiration - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (_offer.pending(DateTime.now()) && seconds > 0) {
      _timer = Timer(Duration(seconds: seconds.clamp(1, 60)), () {
        if (mounted) {
          setState(() {});
          _schedule();
        }
      });
    }
  }

  @override
  void didUpdateWidget(GiftPurchaseOfferCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id ||
        oldWidget.message.chatId != widget.message.chatId) {
      _generation++;
      _busy = false;
    }
    if (oldWidget.event != widget.event) {
      _event = widget.event;
      _comparison = null;
      _schedule();
      unawaited(_loadComparison());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_updates?.cancel());
    super.dispose();
  }

  Future<void> _resolve(bool accept) async {
    if (_busy ||
        !_current ||
        !_offer.pending(DateTime.now()) ||
        widget.message.isOutgoing) {
      return;
    }
    final generation = _generation;
    final messageId = widget.message.id;
    final chatId = widget.message.chatId;
    bool current() => _current && generation == _generation;
    setState(() => _busy = true);
    try {
      final price = _offer.price!;
      final rate = accept ? await _service.earnings(price) : null;
      if (!mounted || !current()) return;
      final confirmed = await confirmDialog(
        context,
        title: t(accept ? 'giftOfferAcceptTitle' : 'giftOfferRejectTitle'),
        message: accept
            ? '${t('giftOfferConfirmAccept', {'gift': _offer.title, 'user': widget.actor, 'price': price.label})}\n\n${t('giftOfferProceeds', {'price': price.proceedsLabel(rate!)})}'
            : t('giftOfferConfirmReject', {'user': widget.actor}),
        confirmText: accept
            ? t('giftOfferSellFor', {'price': price.label})
            : t('giftOfferReject'),
        destructive: !accept,
      );
      if (!confirmed || !current() || !_offer.pending(DateTime.now())) return;
      // Re-read after confirmation: expiry or a decision on another client may
      // have happened while the dialog was open. TDLib remains authoritative.
      final latest = await _service.query({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
      if (!mounted || !current()) return;
      final content = latest['content'];
      if (content is! Map<String, dynamic> ||
          content['@type'] != 'messageUpgradedGiftPurchaseOffer') {
        throw StateError('OFFER_UNAVAILABLE');
      }
      _apply(content);
      if (!_offer.pending(DateTime.now())) return;
      if (_offer.price?.amount != price.amount ||
          _offer.price?.ton != price.ton) {
        throw StateError('OFFER_CHANGED');
      }
      await _service.resolve(messageId, accept: accept);
      if (!mounted || !current()) return;
      // Updates normally arrive with the request. Never overwrite a terminal
      // server state with a speculative pending state.
      if (_offer.pending(DateTime.now())) {
        setState(
          () => _event = ServiceMessageEvent(
            type: _event.type,
            actorId: _event.actorId,
            actorIsChat: _event.actorIsChat,
            fields: {
              ..._event.fields,
              'state': accept
                  ? 'giftPurchaseOfferStateAccepted'
                  : 'giftPurchaseOfferStateRejected',
            },
            userIds: _event.userIds,
          ),
        );
        _schedule();
      }
    } catch (_) {
      if (current()) {
        try {
          final latest = await _service.query({
            '@type': 'getMessage',
            'chat_id': chatId,
            'message_id': messageId,
          });
          if (current() && latest['content'] is Map<String, dynamic>) {
            _apply(latest['content'] as Map<String, dynamic>);
          }
        } catch (_) {}
      }
      if (mounted && current()) showToast(context, t('giftOfferFailed'));
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final offer = _offer;
    final price = offer.price?.label ?? '—';
    final foreground = serviceMessageForegroundColor(context);
    final background = serviceMessageBackgroundColor(context);
    final pending = offer.pending(DateTime.now());
    final expired = offer.expired(DateTime.now());
    final stateKey = expired
        ? 'giftOfferExpired'
        : offer.state == 'giftPurchaseOfferStateAccepted'
        ? 'giftOfferAccepted'
        : offer.rejectedEvent || offer.state == 'giftPurchaseOfferStateRejected'
        ? 'giftOfferRejected'
        : 'giftOfferPending';
    final seconds =
        (offer.expiration - DateTime.now().millisecondsSinceEpoch ~/ 1000)
            .clamp(0, 259200);
    final hours = seconds ~/ 3600;
    final minutes = seconds % 3600 ~/ 60;
    final remaining = hours > 0
        ? t('giftOfferHours', {'hours': hours, 'minutes': minutes})
        : t('giftOfferMinutes', {'minutes': minutes == 0 ? 1 : minutes});
    final stickerRaw = offer.fields['gift_model_sticker'];
    final sticker = stickerRaw is Map
        ? GiftParse.stickerMedia(Map<String, dynamic>.from(stickerRaw))
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DesktopClickable(
                      onTap: offer.name.isEmpty
                          ? null
                          : () => unawaited(
                              openUpgradedGiftDetail(
                                context,
                                giftName: offer.name,
                              ),
                            ),
                      child: sticker != null
                          ? GiftStickerView(
                              media: sticker,
                              active: widget.active,
                            )
                          : Icon(
                              Icons.card_giftcard,
                              size: 64,
                              color: foreground,
                            ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      t(
                        offer.rejectedEvent
                            ? (expired
                                  ? 'giftOfferExpiredSummary'
                                  : 'giftOfferRejectedSummary')
                            : widget.message.isOutgoing
                            ? 'giftOfferOutgoing'
                            : 'giftOfferIncoming',
                        {
                          'user': widget.actor,
                          'gift': offer.title,
                          'price': price,
                        },
                      ),
                      textAlign: TextAlign.center,
                      style: AppTextStyle.body(foreground),
                    ),
                    if (pending && _comparisonText.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _comparisonText,
                        textAlign: TextAlign.center,
                        style: AppTextStyle.footnote(foreground),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      pending
                          ? t('giftOfferExpires', {'time': remaining})
                          : t(stateKey),
                      textAlign: TextAlign.center,
                      style: AppTextStyle.footnote(foreground),
                    ),
                  ],
                ),
              ),
              if (pending &&
                  !widget.message.isOutgoing &&
                  widget.message.id > 0) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    for (final accept in [false, true]) ...[
                      if (accept) const SizedBox(width: 4),
                      Expanded(
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: foreground,
                            backgroundColor: background,
                            minimumSize: const Size(0, 44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.control,
                              ),
                            ),
                          ),
                          onPressed: _busy ? null : () => _resolve(accept),
                          icon: Icon(
                            accept ? NavoGlyph.circleCheck : Icons.cancel,
                            size: 18,
                          ),
                          label: Text(
                            t(accept ? 'giftOfferAccept' : 'giftOfferReject'),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
