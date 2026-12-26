import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../components/app_icons.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import 'mini_app_bridge.dart';
import 'mini_app_card.dart';
import 'mini_app_operations.dart';
import 'mini_app_webview.dart';

String? paymentUrl(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri.toString()
      : null;
}

int _sum(TdObject invoice) => invoice
    .objects('price_parts')!
    .fold<int>(0, (total, part) => total + part.int64('amount')!);

/// TDLib price parts are in minor units. Keep the sum and decimal split exact.
String miniAppPrice(TdObject type, [TdObject? shipping]) {
  if (type.type == 'paymentFormTypeStars' ||
      type.type == 'paymentFormTypeStarSubscription') {
    final count = (type.obj('pricing') ?? type).int64('star_count')!;
    if (count <= 0) throw const FormatException();
    return '⭐ $count';
  }
  final invoice = type.obj('invoice')!;
  final currency = invoice['currency'] as String;
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) throw const FormatException();
  final total = _sum(invoice) + (shipping == null ? 0 : _sum(shipping));
  if (total <= 0) throw const FormatException();
  final digits = NumberFormat.currency(
    name: currency,
    locale: 'en_US',
  ).decimalDigits!;
  final raw = total.toString().padLeft(digits + 1, '0');
  final split = raw.length - digits;
  return digits == 0
      ? '$currency $raw'
      : '$currency ${raw.substring(0, split)}.${raw.substring(split)}';
}

class MiniAppCheckout extends StatefulWidget {
  const MiniAppCheckout({
    super.key,
    required this.form,
    required this.slug,
    required this.call,
    required this.external,
    this.paidMedia = false,
  });
  final TdObject form;
  final bool paidMedia;
  final String slug;
  final MiniAppCall call;
  final Future<bool> Function(String) external;
  @override
  State<MiniAppCheckout> createState() => _MiniAppCheckoutState();
}

class _MiniAppCheckoutState extends State<MiniAppCheckout> {
  late final type = widget.form.obj('type')!;
  late final invoice = type.obj('invoice');
  late final fields = AppStrings.t(AppStringKeys.miniAppFields).split(';');
  static const names = [
    'name',
    'phone_number',
    'email_address',
    'country_code',
    'state',
    'city',
    'street_line1',
    'postal_code',
  ];
  final values = <String, String>{};
  final password = TextEditingController();
  TdObject? credentials, shipping;
  List<TdObject> options = [];
  String? gateway, method;
  bool card = false;
  bool busy = false, accepted = false, validated = false, invalid = false;
  bool get needsInfo =>
      invoice != null && !validated && names.any(requiredField);
  bool requiredField(String name) =>
      invoice?['need_${names.indexOf(name) < 3 ? name : "shipping_address"}'] ==
      true;
  TdObject get reference => {'slug': widget.slug, 'id': widget.form['id']};
  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  Future<void> _validate() async {
    if (busy) return;
    setState(() {
      busy = true;
      invalid = false;
    });
    try {
      final info = await widget.call('order', {
        ...reference,
        'info': {
          '@type': 'orderInfo',
          for (final key in names.take(3))
            if (requiredField(key)) key: values[key] ?? '',
          if (requiredField('country_code'))
            'shipping_address': {
              '@type': 'address',
              for (final key in names.skip(3)) key: values[key] ?? '',
            },
        },
      });
      if (!mounted) return;
      options = info.objects('shipping_options') ?? [];
      if (invoice?['is_flexible'] == true && options.isEmpty) {
        throw const FormatException();
      }
      shipping = options.firstOrNull;
      validated = true;
    } catch (_) {
      invalid = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _finish(String status) {
    if (mounted && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context, status);
    }
  }

  Future<void> _pay() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final secret = password.text;
      password.clear();
      final result = await widget.call('pay', {
        ...reference,
        'credentials': credentials,
        'shipping': shipping?['id'],
        if (credentials?.type == 'inputCredentialsSaved') 'password': secret,
      });
      if (!mounted) return;
      final url = paymentUrl(result['url']);
      if (result['status'] == 'pending' && url != null) {
        // An unavailable browser does not prove the transaction failed.
        try {
          await widget.external(url);
        } catch (_) {}
      }
      _finish(result.str('status') ?? 'failed');
    } catch (_) {
      _finish('failed');
    } finally {
      if (mounted) password.clear();
    }
  }

  void _token(String raw) {
    if (!mounted || gateway == null) return;
    final event = parseMiniAppBridgeMessage(raw);
    if (event == null || event.eventType != 'payment_form_submit') return;
    try {
      final data = jsonDecode(event.eventData) as TdObject;
      final token = data.obj('credentials');
      if (token == null || token.isEmpty) throw const FormatException();
      setState(() {
        credentials = {
          '@type': 'inputCredentialsNew',
          'data': jsonEncode(token),
          'allow_save': false,
        };
        method = data.str('title') ?? Uri.parse(gateway!).host;
        gateway = null;
      });
    } catch (_) {
      _finish('failed');
    }
  }

  Iterable<Widget> _methods() sync* {
    if (!card) {
      for (final saved in type.objects('saved_credentials') ?? <TdObject>[]) {
        yield ListTile(
          leading: const Icon(Icons.credit_card),
          title: Text(saved.str('title') ?? ''),
          onTap: () {
            setState(() {
              credentials = {
                '@type': 'inputCredentialsSaved',
                'saved_credentials_id': saved['id'],
              };
              method = saved.str('title');
            });
          },
        );
      }
      for (final option in [
        type.obj('payment_provider'),
        ...?type.objects('additional_payment_options'),
      ]) {
        final url = paymentUrl(option?['url']);
        if (url != null) {
          yield ListTile(
            title: Text(option?.str('title') ?? Uri.parse(url).host),
            trailing: Icon(NavoGlyph.next(context)),
            onTap: () => setState(() => gateway = url),
          );
        }
      }
    }
    final provider = type.obj('payment_provider');
    final test = invoice?['is_test'] == true;
    if (provider != null &&
        miniAppTokenEndpoint(provider, test: test) != null) {
      if (card) {
        yield MiniAppCard(
          provider: provider,
          test: test,
          onToken: (token, title) {
            setState(() {
              credentials = {
                '@type': 'inputCredentialsNew',
                'data': jsonEncode(token),
                'allow_save': false,
              };
              method = title;
              card = false;
            });
          },
        );
      } else {
        yield ListTile(
          leading: const Icon(Icons.credit_card),
          title: Text(
            provider.type == 'paymentProviderStripe' ? 'Stripe' : 'SmartGlocal',
          ),
          trailing: Icon(NavoGlyph.next(context)),
          onTap: () => setState(() => card = true),
        );
      }
    }
    if (card || widget.slug.isEmpty) return;
    yield NavoGlassButton(
      onPressed: busy
          ? null
          : () async {
              setState(() => busy = true);
              try {
                final opened = await widget.external(
                  'https://t.me/\$${widget.slug}',
                );
                _finish(opened ? 'pending' : 'failed');
              } catch (_) {
                _finish('failed');
              }
            },
      child: Text(AppStrings.t(AppStringKeys.miniAppExternal)),
    );
  }

  @override
  Widget build(BuildContext context) {
    const t = AppStrings.t;
    final url = gateway;
    final price = miniAppPrice(type, shipping);
    if (widget.paidMedia && type.type == 'paymentFormTypeStars') {
      final title = widget.form.obj('product_info')?.str('title')?.trim() ?? '';
      return PopScope<String>(
        canPop: !busy,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title.isNotEmpty && title != t(AppStringKeys.paidMediaLabel))
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            Text(widget.form.str('seller') ?? '', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            NavoGlassButton(
              prominent: true,
              onPressed: busy ? null : _pay,
              child: busy
                  ? const NavoBusyIndicator()
                  : Text(
                      t('paidMediaUnlock', {
                        'value1': type.int64('star_count'),
                      }),
                    ),
            ),
            TextButton(
              onPressed: busy ? null : () => _finish('cancelled'),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
          ],
        ),
      );
    }
    final period =
        type.obj('pricing')?.integer('period') ??
        invoice?.integer('subscription_period') ??
        0;
    final terms =
        paymentUrl(invoice?['recurring_payment_terms_of_service_url']) ??
        paymentUrl(invoice?['terms_of_service_url']);
    final saved = credentials?.type == 'inputCredentialsSaved';
    return PopScope<String>(
      canPop: !busy,
      child: Scaffold(
        appBar: NavoGlassAppBar(
          title: Text(
            url == null ? t(AppStringKeys.miniAppInvoice) : Uri.parse(url).host,
          ),
          leading: NavoGlassIconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(NavoGlyph.xmark),
            onPressed: busy
                ? null
                : () {
                    if (card) {
                      setState(() => card = false);
                    } else if (url != null) {
                      setState(() => gateway = null);
                    } else {
                      _finish('cancelled');
                    }
                  },
          ),
        ),
        body: SafeArea(
          child: url != null
              ? MiniAppWebView(
                  url: url,
                  onBridgeMessage: _token,
                  onLoadError: (_) => _finish('failed'),
                  onInitFailed: (_) => _finish('failed'),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(22),
                      children: [
                        if (invoice?['is_test'] == true)
                          Text(t(AppStringKeys.miniAppTest)),
                        Text(
                          widget.form.obj('product_info')?.str('title') ?? '',
                          style: Theme.of(context).textTheme.titleLarge,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(widget.form['seller'] as String),
                        const SizedBox(height: 16),
                        Text(
                          price,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        if (period > 0)
                          Text(
                            t(AppStringKeys.miniAppRecurring, {
                              'days': period / 86400 == period ~/ 86400
                                  ? period ~/ 86400
                                  : period / 86400,
                            }),
                          ),
                        const SizedBox(height: 16),
                        if (busy)
                          const Center(child: NavoBusyIndicator())
                        else if (needsInfo) ...[
                          for (final key in names)
                            if (requiredField(key))
                              TextFormField(
                                key: ValueKey(key),
                                initialValue: values[key],
                                decoration: InputDecoration(
                                  labelText: fields[names.indexOf(key)],
                                ),
                                onChanged: (v) =>
                                    values[key] = key == 'country_code'
                                    ? v.trim().toUpperCase()
                                    : v.trim(),
                              ),
                          if (invalid) Text(t(AppStringKeys.miniAppInvalid)),
                          NavoGlassButton(
                            prominent: true,
                            onPressed: _validate,
                            child: Text(t(AppStringKeys.createGroupNext)),
                          ),
                        ] else ...[
                          for (final option in options)
                            ListTile(
                              title: Text(option.str('title') ?? ''),
                              subtitle: Text(miniAppPrice(type, option)),
                              trailing: identical(option, shipping)
                                  ? const Icon(NavoGlyph.check)
                                  : null,
                              onTap: () => setState(() => shipping = option),
                            ),
                          if (invoice != null && credentials == null) ...[
                            Text(t(AppStringKeys.miniAppGateway)),
                            ..._methods(),
                          ] else ...[
                            if (credentials != null)
                              ListTile(
                                title: Text(method ?? ''),
                                trailing: const Icon(NavoGlyph.pen),
                                onTap: () => setState(() {
                                  credentials = null;
                                  password.clear();
                                }),
                              ),
                            if (saved && widget.form['temporary'] != true)
                              TextField(
                                controller: password,
                                obscureText: true,
                                enableSuggestions: false,
                                autocorrect: false,
                                decoration: InputDecoration(
                                  labelText: t(
                                    AppStringKeys.loginTwoStepPassword,
                                  ),
                                ),
                              ),
                            if (terms != null) ...[
                              TextButton(
                                onPressed: () => widget.external(terms),
                                child: Text(terms),
                              ),
                              CheckboxListTile(
                                value: accepted,
                                title: Text(t(AppStringKeys.miniAppTerms)),
                                onChanged: (v) =>
                                    setState(() => accepted = v == true),
                              ),
                            ],
                            NavoGlassButton(
                              prominent: true,
                              onPressed: terms != null && !accepted
                                  ? null
                                  : _pay,
                              child: Text(
                                t(AppStringKeys.miniAppPay, {'price': price}),
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
