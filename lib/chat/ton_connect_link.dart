import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';

/// TDLib has already unpacked the Telegram startapp parameter. Only forward
/// a v2 testnet connection, never an embedded transaction or arbitrary return URL.
class TonConnectLink {
  const TonConnectLink._(this.host, this.uri, this.needsProof);

  final String host;
  final Uri uri;
  final bool needsProof;

  static TonConnectLink? fromTd(TdObject type) {
    if (type.type != 'internalLinkTypeTonConnect' ||
        type['version'] != 2 ||
        (type['rpc_request'] ?? '') != '') {
      return null;
    }
    final id = type.str('dapp_client_id') ?? '';
    if (!RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(id)) return null;
    final request = type.obj('connect_request');
    final manifest = request?.str('manifest_url') ?? '';
    final url = Uri.tryParse(manifest);
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasPort ||
        url.hasFragment ||
        !RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(url.host)) {
      return null;
    }
    final raw = request?['items'];
    if (raw is! List || raw.isEmpty || raw.length > 2) return null;
    var address = false;
    var proof = false;
    final items = <Map<String, String>>[];
    for (final item in raw) {
      if (item is! TdObject) return null;
      switch (item.type) {
        case 'tonConnectConnectItemAddress':
          if (address || item['network'] != '-3') return null;
          address = true;
          items.add({'name': 'ton_addr', 'network': '-3'});
        case 'tonConnectConnectItemProof':
          final payload = item.str('payload');
          if (proof || payload == null || payload.isEmpty) return null;
          proof = true;
          items.add({'name': 'ton_proof', 'payload': payload});
        default:
          return null;
      }
    }
    if (!address) return null;
    final trace = type.str('trace_id') ?? '';
    final ret = type.str('return_strategy');
    final params = <String, String>{
      'v': '2',
      'id': id,
      if (RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(trace)) 'trace_id': trace,
      'r': jsonEncode({'manifestUrl': manifest, 'items': items}),
      'ret': switch (ret) {
        'none' => 'none',
        'googlechrome://' => 'googlechrome://',
        _ => 'back',
      },
    };
    final query = params.entries
        .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
        .join('&');
    if (query.length > 2200) return null;
    return TonConnectLink._(url.host, Uri.parse('tc://?$query'), proof);
  }
}

Future<void> openTonConnectLink(
  BuildContext context,
  TdObject type, {
  required bool Function() isCurrent,
}) async {
  final request = TonConnectLink.fromTd(type);
  if (request == null) {
    showToast(context, AppStrings.t('tonConnectInvalid'));
    return;
  }
  await showGlassSheet<void>(
    context: context,
    builder: (_) => TonConnectSheet(
      request: request,
      isCurrent: isCurrent,
      openWallet: (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
    ),
  );
}

class TonConnectSheet extends StatefulWidget {
  const TonConnectSheet({
    super.key,
    required this.request,
    required this.isCurrent,
    required this.openWallet,
  });

  final TonConnectLink request;
  final bool Function() isCurrent;
  final Future<bool> Function(Uri) openWallet;

  @override
  State<TonConnectSheet> createState() => _TonConnectSheetState();
}

class _TonConnectSheetState extends State<TonConnectSheet> {
  bool _busy = false;
  bool _qr = false;
  bool _unavailable = false;

  Future<void> _launch() async {
    if (_busy || !widget.isCurrent()) return;
    setState(() => _busy = true);
    var opened = false;
    try {
      opened = await widget.openWallet(widget.request.uri);
    } catch (_) {
      // A platform exception may include the full private request URI.
    }
    if (!mounted) return;
    if (opened) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _unavailable = true;
      _qr = widget.isCurrent();
    });
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final t = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'TON Connect · ${AppStrings.t("tonConnectTestnet")}',
              style: t.titleLarge,
            ),
            const SizedBox(height: 12),
            Text(
              request.host,
              style: t.titleMedium,
              textDirection: TextDirection.ltr,
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.t(
                request.needsProof ? 'tonConnectProof' : 'tonConnectAddress',
              ),
            ),
            const SizedBox(height: 10),
            Text(AppStrings.t('tonConnectHint'), style: t.bodySmall),
            if (_unavailable) ...[
              const SizedBox(height: 10),
              Text(AppStrings.t('tonConnectUnavailable')),
            ],
            if (_qr && widget.isCurrent())
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: QrImageView(
                    data: request.uri.toString(),
                    size: 244,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
            const SizedBox(height: 18),
            NavoGlassButton(
              icon: const Icon(Icons.account_balance_wallet_outlined, size: 20),
              prominent: true,
              label: AppStrings.t('tonConnectOpen'),
              onPressed: _busy ? null : _launch,
            ),
            if (!_qr)
              TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        if (widget.isCurrent()) setState(() => _qr = true);
                      },
                child: Text(AppStrings.t('tonConnectQr')),
              ),
          ],
        ),
      ),
    );
  }
}
