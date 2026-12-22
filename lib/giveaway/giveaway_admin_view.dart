import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/navo_router.dart';
import '../auth/country_picker.dart';
import '../chat/chat_picker_view.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/page_layout.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../miniapp/telegram_invoice_checkout.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'giveaway_orders.dart';
import 'giveaway_service.dart';

Future<void> openGiveawayAdmin(
  BuildContext context,
  int chatId, {
  int? expectedClientId,
  String? prepaidId,
}) async {
  final session = GiveawaySession.capture();
  if (!session.canOpen(expectedClientId)) return;
  await NavoRouter.pushPage<void>(
    context,
    _GiveawayAdminPage(
      prepaidId: prepaidId,
      admin: GiveawayAdmin(
        session,
        chatId,
        direct: telegramDirectInvoiceSupported,
      ),
    ),
  );
}

class _GiveawayAdminPage extends StatefulWidget {
  const _GiveawayAdminPage({required this.admin, this.prepaidId});
  final String? prepaidId;
  final GiveawayAdmin admin;
  @override
  State<_GiveawayAdminPage> createState() => _GiveawayAdminPageState();
}

class _GiveawayAdminPageState extends State<_GiveawayAdminPage> {
  GiveawayAdmin get _admin => widget.admin;
  GiveawayChat? _host;
  GiveawayLimits? _limits;
  final _description = TextEditingController();
  final _extra = <int, String>{};
  final _countries = <String>{};
  final _offers = <GiveawayOffer>[];
  GiveawayOffer? _selected;
  bool _busy = false,
      _enabled = false,
      _starsBlocked = false,
      _newOnly = false,
      _public = true,
      _denied = false;
  bool _catalogError = false;
  int _until = (giveawayNow ~/ 60) * 60 + 7 * 86400;
  bool get _active => mounted && _admin.session.current();
  AppLocalizations get l => context.l10n;
  String get _permissions => l.t(AppStringKeys.giveawayRights);

  @override
  void initState() {
    super.initState();
    unawaited(_guard(_load));
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() run) async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    try {
      await run();
    } catch (error) {
      if (!mounted || !_active) return;
      _denied = error is GiveawayPermissionError;
      showToast(
        context,
        _denied
            ? _permissions
            : error is FormatException
            ? l.t(AppStringKeys.giveawayInvalid)
            : error is GiveawayUnavailable
            ? l.t(AppStringKeys.giveawayOfferChanged)
            : l.t(AppStringKeys.giveawayVerifyError),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    _denied = false;
    _selected = null;
    _offers.clear();
    _catalogError = false;
    _host = null;
    _limits = null;
    _host = await _admin.initialize();
    _limits = await _admin.limits();
    if (_until > giveawayNow + _limits!.duration) {
      _until = ((giveawayNow + _limits!.duration) ~/ 60) * 60;
    }
    Future<void> loadOptions(bool? stars) async {
      try {
        _offers.addAll(await _admin.catalog(stars: stars));
      } catch (_) {
        _catalogError = true;
      }
    }

    await loadOptions(null);
    // A prepaid shortcut must never fall back to a new paid purchase.
    final id = widget.prepaidId;
    if (id != null) {
      _offers.removeWhere((offer) => !offer.isPrepaid || offer.prepaid != id);
      if (_offers.length != 1) throw const GiveawayUnavailable();
      _selected = _offers.single;
      return;
    }
    if (_active) setState(() {});
    try {
      final access = await _admin.purchaseAccess();
      _enabled = access.premium;
      _starsBlocked = !access.stars;
    } catch (_) {
      _enabled = false;
      _catalogError = true;
    }
    if (_enabled) {
      await Future.wait([
        if (!_starsBlocked) loadOptions(true),
        loadOptions(false),
      ]);
    }
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final last = now.add(Duration(seconds: _limits!.duration));
    final initial = DateTime.fromMillisecondsSinceEpoch(_until * 1000);
    final day = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: last,
      initialDate: initial.isBefore(now) ? now : initial,
    );
    if (!_active || day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!_active || time == null) return;
    _until =
        DateTime(
          day.year,
          day.month,
          day.day,
          time.hour,
          time.minute,
        ).millisecondsSinceEpoch ~/
        1000;
  }

  Future<void> _addChat() async {
    final choice = await NavoRouter.pushPage<ChatSummary>(
      context,
      ChatPickerView(
        chatFilter: (c) =>
            (c.kind == ChatKind.channel || c.kind == ChatKind.group) &&
            c.id != _admin.host &&
            !_extra.containsKey(c.id),
      ),
    );
    if (!_active || choice == null) return;
    final chat = await _admin.session.chat(choice.id, adminId: _admin.owner);
    _extra[chat.id] = chat.name;
  }

  Future<void> _addCountry() async {
    final country = await NavoRouter.pushPage<Country>(
      context,
      const CountryPickerView(),
    );
    if (_active && country != null && country.iso != 'FT') {
      _countries.add(country.iso);
    }
  }

  String _status(GiveawayOrder order) {
    if (order.unresolved && order.data.boolean('consumed') == true) {
      return l.t(AppStringKeys.giveawayRemoved);
    }
    if (order.paymentUnconfirmed) {
      return l.t(AppStringKeys.giveawayVerifyPayment);
    }
    return switch (order.state) {
      GiveawayState.pending => l.t(AppStringKeys.giveawayPending),
      GiveawayState.verifying => l.t(AppStringKeys.giveawayVerifying),
      GiveawayState.unknown => l.t(AppStringKeys.giveawayNoRetry),
      GiveawayState.paid => l.t(AppStringKeys.giveawayPaid),
      GiveawayState.published => l.t(AppStringKeys.giveawayPublished),
      GiveawayState.canceled => l.t(AppStringKeys.giveawayCanceled),
      GiveawayState.failed => l.t(AppStringKeys.giveawayFailed),
    };
  }

  Future<bool?> _checkout(TdObject invoice) async {
    if (!_active) return false;
    final result = await openTelegramInvoiceCheckout(
      context,
      inputInvoice: invoice,
      clientId: _admin.session.clientId,
    );
    if (result == false) {
      final key = invoiceJournalKey(_admin.owner, invoice);
      final value = (await SharedPreferences.getInstance()).getString(key);
      if (value == 'failed') throw const GiveawayPaymentFailed();
    }
    return result;
  }

  Future<void> _preview() async {
    final option = _selected!;
    final rules = _limits!.parameters(
      host: _admin.host,
      additional: _extra.keys.toList(),
      until: _until,
      onlyNew: _newOnly,
      public: _public,
      countryCodes: _countries.toList(),
      description: _description.text.trim(),
    );
    if (_admin.orders.any((o) => o.blocks(option, rules))) {
      throw const GiveawayUnavailable();
    }
    final text = [
      _host!.name,
      option.prize(l),
      if (option.isPrepaid)
        '${l.t(AppStringKeys.giveawayPrepaid)} ${option.price}'
      else
        '${l.t(AppStringKeys.giveawayDue)} · ${option.price}',
      '${l.t(AppStringKeys.giveawayDraw)} · ${giveawayDate(_until)}',
      _newOnly
          ? l.t(AppStringKeys.giveawayNewMembers)
          : l.t(AppStringKeys.giveawayAllMembers),
      _public
          ? l.t(AppStringKeys.giveawayPublic)
          : l.t(AppStringKeys.giveawayPrivate),
      _countries.isEmpty
          ? l.t(AppStringKeys.giveawayAllRegions)
          : _countries.map((code) => giveawayCountry(l, code)).join(', '),
      if (_extra.isNotEmpty)
        '${l.t(AppStringKeys.giveawayAlsoJoin)} · ${_extra.values.join(", ")}',
      if (_description.text.trim().isNotEmpty)
        '${l.t(AppStringKeys.giveawayExtraPrize)} · ${_description.text.trim()}',
    ];
    final ok = await confirmDialog(
      context,
      title: l.t(AppStringKeys.giveawayPreview),
      message: text.join('\n'),
      confirmText: option.isPrepaid
          ? l.t(AppStringKeys.giveawayLaunch)
          : l.t(AppStringKeys.giveawayContinue),
    );
    if (!ok || !_active) return;
    final order = await _admin.submit(
      option,
      rules,
      _checkout,
      visible: () => _active && ModalRoute.isCurrentOf(context) != false,
    );
    if (!_active || !mounted) return;
    showToast(context, _status(order));
    _selected = null;
    if (option.isPrepaid && order.unresolved ||
        order.state == GiveawayState.published) {
      _offers.remove(option);
    }
  }

  Widget _order(GiveawayOrder order) {
    final data = order.data;
    final offer = GiveawayOffer(
      winners: data.integer('winners')!,
      stars: data.int64('stars')!,
      months: data.integer('months')!,
      prepaid: order.prepaid,
      amount: data.int64('amount')!,
      currency: data.str('currency')!,
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(_status(order)),
      subtitle: Text(
        '${giveawayDate(data.integer("date")!)} · ${offer.prize(l)} · ${offer.price}',
      ),
      trailing: order.unresolved
          ? TextButton(
              onPressed: () => _guard(() => _admin.reconcile(order)),
              child: Text(
                order.cursor > 0
                    ? l.t(AppStringKeys.giveawayContinueCheck)
                    : l.t(AppStringKeys.giveawayVerify),
              ),
            )
          : order.post > 0
          ? const Icon(Icons.chevron_right)
          : null,
      onTap: order.post <= 0
          ? null
          : () {
              if (_active) {
                NavoRouter.openChatById(
                  context,
                  chatId: _admin.host,
                  title: _host!.name,
                  messageId: order.post,
                );
              }
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final limits = _limits;
    return Scaffold(
      body: SafeArea(
        child: NavoPageContent(
          child: Column(
            children: [
              NavHeader(
                title: l.t(AppStringKeys.navoCreateGiveaway),
                trailingIcon: Icons.refresh,
                onTrailing: _busy ? null : () => _guard(_load),
              ),
              if (_busy) const LinearProgressIndicator(),
              Expanded(
                child: AbsorbPointer(
                  absorbing: _busy,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                    children: [
                      if (!_admin.session.current())
                        Text(l.t(AppStringKeys.giveawayChangedAccount))
                      else if (_host == null || limits == null) ...[
                        if (!_busy)
                          Text(
                            _denied
                                ? _permissions
                                : l.t(AppStringKeys.giveawayLoadError),
                          ),
                      ] else ...[
                        Text(
                          _host!.name,
                          style: AppTextStyle.title(context.colors.textPrimary),
                        ),
                        if (_admin.orders.isNotEmpty) ...[
                          const Divider(height: 24),
                          Text(l.t(AppStringKeys.giveawayHistory)),
                          for (final order in _admin.orders.where(
                            (o) => o.unresolved || o.paymentUnconfirmed,
                          ))
                            _order(order),
                          if (_admin.orders.any(
                            (o) => !o.unresolved && !o.paymentUnconfirmed,
                          ))
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: Text(
                                l.t(AppStringKeys.giveawayPastOrders),
                              ),
                              children: [
                                for (final order in _admin.orders.where(
                                  (o) => !o.unresolved && !o.paymentUnconfirmed,
                                ))
                                  _order(order),
                              ],
                            ),
                        ],
                        const Divider(height: 24),
                        if (widget.prepaidId == null && !_enabled && !_busy)
                          Text(
                            !_admin.direct
                                ? l.t(AppStringKeys.giveawayChannelBlocked)
                                : l.t(AppStringKeys.giveawayPurchaseBlocked),
                          ),
                        if (_enabled && _starsBlocked && !_busy)
                          Text(l.t(AppStringKeys.giveawayStarsBlocked)),
                        if (_catalogError)
                          Text(l.t(AppStringKeys.giveawayPartialCatalog)),
                        for (final group in [null, true, false])
                          if (_offers.any(
                            (o) => group == null
                                ? o.isPrepaid
                                : !o.isPrepaid && (o.stars > 0) == group,
                          ))
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              initiallyExpanded: group == null,
                              title: Text(
                                group == null
                                    ? l.t(AppStringKeys.giveawayPrepaidList)
                                    : group
                                    ? 'Telegram Stars'
                                    : 'Telegram Premium',
                              ),
                              children: [
                                for (final offer in _offers.where(
                                  (o) => group == null
                                      ? o.isPrepaid
                                      : !o.isPrepaid && (o.stars > 0) == group,
                                ))
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(offer.prize(l)),
                                    subtitle: Text(offer.price),
                                    trailing: Icon(
                                      _selected == offer
                                          ? Icons.radio_button_checked
                                          : Icons.radio_button_off,
                                    ),
                                    selected: _selected == offer,
                                    onTap: () =>
                                        setState(() => _selected = offer),
                                  ),
                              ],
                            ),
                        if (_offers.isEmpty && !_busy)
                          Text(l.t(AppStringKeys.giveawayNoOffers)),
                        if (_selected != null) ...[
                          const Divider(height: 24),
                          Text(
                            _selected!.prize(l),
                            style: AppTextStyle.title(context.colors.action),
                          ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(l.t(AppStringKeys.giveawayLocalDraw)),
                            subtitle: Text(giveawayDate(_until)),
                            trailing: const Icon(Icons.calendar_month_outlined),
                            onTap: () => _guard(_pickTime),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(l.t(AppStringKeys.giveawayNewMembers)),
                            value: _newOnly,
                            onChanged: (v) => setState(() => _newOnly = v),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(l.t(AppStringKeys.giveawayPublic)),
                            value: _public,
                            onChanged: (v) => setState(() => _public = v),
                          ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(l.t(AppStringKeys.giveawayMoreChats)),
                            trailing: const Icon(Icons.add),
                            onTap: _extra.length >= limits.chats
                                ? null
                                : () => _guard(_addChat),
                          ),
                          Wrap(
                            spacing: 6,
                            children: [
                              for (final chat in _extra.entries)
                                InputChip(
                                  label: Text(chat.value),
                                  onDeleted: () =>
                                      setState(() => _extra.remove(chat.key)),
                                ),
                            ],
                          ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              l.t(AppStringKeys.giveawayAllowedRegions),
                            ),
                            subtitle: _countries.isEmpty
                                ? Text(l.t(AppStringKeys.giveawayAllRegions))
                                : null,
                            trailing: const Icon(Icons.add),
                            onTap: _countries.length >= limits.countries
                                ? null
                                : () => _guard(_addCountry),
                          ),
                          Wrap(
                            spacing: 6,
                            children: [
                              for (final code in _countries)
                                InputChip(
                                  label: Text(giveawayCountry(l, code)),
                                  onDeleted: () =>
                                      setState(() => _countries.remove(code)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          NavoGlassTextField(
                            controller: _description,
                            maxLength: 128,
                            maxLines: 3,
                            placeholder: l.t(
                              AppStringKeys.giveawayOptionalPrize,
                            ),
                          ),
                          const SizedBox(height: 16),
                          NavoGlassButton(
                            prominent: true,
                            onPressed: () => _guard(_preview),
                            label: l.t(AppStringKeys.giveawayPreview),
                          ),
                        ],
                      ],
                    ],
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
