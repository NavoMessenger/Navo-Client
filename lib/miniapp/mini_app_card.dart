import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';

/// Only provider-owned HTTPS endpoints can receive card data. Never follow a
/// redirect or accept an endpoint from a WebView event.
Uri? miniAppTokenEndpoint(TdObject provider, {required bool test}) {
  if (provider.type == 'paymentProviderStripe') {
    final key = provider.str('publishable_key') ?? '';
    if (!key.startsWith(test ? 'pk_test_' : 'pk_live_')) return null;
    return Uri.https('api.stripe.com', '/v1/tokens');
  }
  if (provider.type != 'paymentProviderSmartGlocal' ||
      (provider.str('public_token') ?? '').isEmpty) {
    return null;
  }
  const path = '/cds/v1/tokenize/card';
  final supplied = provider.str('tokenize_url') ?? '';
  final host = test
      ? 'tgb-playground.smart-glocal.com'
      : 'tgb.smart-glocal.com';
  if (supplied.isEmpty) return Uri.https(host, path);
  final url = Uri.tryParse(supplied);
  if (url == null ||
      url.scheme != 'https' ||
      url.userInfo.isNotEmpty ||
      url.port != 443 ||
      url.hasQuery ||
      url.hasFragment ||
      url.path != path ||
      !RegExp(r'^[a-z0-9-]+\.smart-glocal\.com$').hasMatch(url.host)) {
    return null;
  }
  if (test != (url.host == 'tgb-playground.smart-glocal.com')) return null;
  return Uri.https(url.host, path);
}

/// A provider-specific client. The caller receives a token, never the input
/// fields. This transport has no account cookies, interceptors or retries.
Future<TdObject> _tokenize(
  HttpClient client,
  TdObject provider,
  bool test,
  Map<String, String> fields,
) async {
  final uri = miniAppTokenEndpoint(provider, test: test)!;
  final stripe = provider.type == 'paymentProviderStripe';
  client.connectionTimeout = const Duration(seconds: 12);
  try {
    final request = await client.postUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (stripe) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${provider['publishable_key']}',
      );
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      request.add(
        utf8.encode(
          Uri(
            queryParameters: {
              for (final e in fields.entries) 'card[${e.key}]': e.value,
            },
          ).query,
        ),
      );
    } else {
      request.headers.set('X-PUBLIC-TOKEN', provider['public_token'] as String);
      request.headers.contentType = ContentType.json;
      request.add(
        utf8.encode(
          jsonEncode({
            'card': {
              'number': fields['number'],
              'expiration_month': fields['exp_month'],
              'expiration_year': fields['exp_year'],
              'security_code': fields['cvc'],
            },
          }),
        ),
      );
    }
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const FormatException();
    }
    final bytes = <int>[];
    await for (final part in response.timeout(const Duration(seconds: 12))) {
      if (bytes.length + part.length > 65536) throw const FormatException();
      bytes.addAll(part);
    }
    final data = jsonDecode(utf8.decode(bytes)) as TdObject;
    final token = stripe ? data.str('id') : data.obj('data')?.str('token');
    if (token == null || token.isEmpty || stripe && !token.startsWith('tok_')) {
      throw const FormatException();
    }
    return {'type': 'card', if (stripe) 'id': token else 'token': token};
  } finally {
    client.close(force: true);
  }
}

class MiniAppCard extends StatefulWidget {
  const MiniAppCard({
    super.key,
    required this.provider,
    required this.test,
    required this.onToken,
  });
  final TdObject provider;
  final bool test;
  final void Function(TdObject token, String title) onToken;
  @override
  State<MiniAppCard> createState() => _MiniAppCardState();
}

class _MiniAppCardState extends State<MiniAppCard> {
  HttpClient? _client;
  final _inputs = <String, TextEditingController>{};
  bool _busy = false, _error = false;
  @override
  void dispose() {
    _client?.close(force: true);
    for (final field in _inputs.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = false;
    });
    final values = {
      for (final e in _inputs.entries) e.key: e.value.text.trim(),
    };
    try {
      final number = values['number']!;
      final month = int.tryParse(values['exp_month']!) ?? 0;
      final year = int.tryParse(values['exp_year']!) ?? 0;
      if (number.length < 12 ||
          month < 1 ||
          month > 12 ||
          year < 1 ||
          values['cvc']!.length < 3 ||
          values.values.any((s) => s.isEmpty)) {
        throw const FormatException();
      }
      values['exp_month'] = month.toString().padLeft(2, '0');
      values['exp_year'] = (2000 + year).toString();
      if (DateTime(2000 + year, month + 1).isBefore(DateTime.now())) {
        throw const FormatException();
      }
      if (values.containsKey('address_country')) {
        values['address_country'] = values['address_country']!.toUpperCase();
      }
      final title = '•••• ${number.substring(number.length - 4)}';
      final token = await _tokenize(
        _client = HttpClient(),
        widget.provider,
        widget.test,
        values,
      );
      if (mounted) widget.onToken(token, title);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = true;
        });
      }
    } finally {
      _client = null;
      values.clear();
      if (mounted) {
        _inputs['cvc']?.clear();
        _inputs['number']?.clear();
      }
    }
  }

  Widget _field(
    String name,
    String label,
    int limit, {
    bool numeric = true,
    bool hide = false,
  }) {
    return TextField(
      controller: _inputs.putIfAbsent(name, TextEditingController.new),
      enabled: !_busy,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      enableSuggestions: false,
      autocorrect: false,
      obscureText: hide,
      enableIMEPersonalizedLearning: false,
      inputFormatters: [
        if (numeric) FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(limit),
      ],
      decoration: InputDecoration(labelText: label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final labels = AppStrings.t(AppStringKeys.miniAppFields).split(';');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(miniAppTokenEndpoint(provider, test: widget.test)!.host),
        _field(
          'number',
          AppStrings.t(AppStringKeys.miniAppCardNumber),
          19,
          hide: true,
        ),
        Row(
          children: [
            Expanded(child: _field('exp_month', 'MM', 2)),
            Expanded(child: _field('exp_year', 'YY', 2)),
            Expanded(child: _field('cvc', 'CVC', 4, hide: true)),
          ],
        ),
        if (provider['need_cardholder_name'] == true)
          _field('name', labels[0], 100, numeric: false),
        if (provider['need_country'] == true)
          _field('address_country', labels[3], 2, numeric: false),
        if (provider['need_postal_code'] == true)
          _field('address_zip', labels[7], 16, numeric: false),
        if (_error) Text(AppStrings.t(AppStringKeys.miniAppInvalid)),
        const SizedBox(height: 12),
        if (_busy)
          const Center(child: NavoBusyIndicator())
        else
          NavoGlassButton(
            prominent: true,
            key: const ValueKey('mini-app-submit-card'),
            onPressed: _submit,
            child: Text(AppStrings.t(AppStringKeys.createGroupNext)),
          ),
      ],
    );
  }
}
