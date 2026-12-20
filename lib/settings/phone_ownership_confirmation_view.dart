import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';

/// Completes Telegram's phone-ownership link to cancel a pending deletion.
class PhoneOwnershipConfirmationView extends StatefulWidget {
  const PhoneOwnershipConfirmationView({
    super.key,
    required this.phoneNumber,
    required this.hash,
    required this.accountSlot,
    required this.clientId,
  });

  final String phoneNumber;
  final String hash;
  final int accountSlot;
  final int clientId;

  @override
  State<PhoneOwnershipConfirmationView> createState() =>
      _PhoneOwnershipConfirmationViewState();
}

class _PhoneOwnershipConfirmationViewState
    extends State<PhoneOwnershipConfirmationView> {
  final _code = TextEditingController();
  Timer? _timer;
  bool _busy = false;
  bool _sent = false;
  bool _canResend = false;
  int _remaining = 0;

  bool get _sameAccount => TdClient.shared.isClientActiveForSlot(
    widget.accountSlot,
    widget.clientId,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sendCode());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _acceptCodeInfo(Map<String, dynamic> info) {
    _timer?.cancel();
    setState(() {
      _sent = true;
      _canResend = info.obj('next_type') != null;
      _remaining = info.integer('timeout') ?? 0;
    });
    if (_remaining <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      if (_remaining <= 1) {
        timer.cancel();
        setState(() => _remaining = 0);
      } else {
        setState(() => _remaining -= 1);
      }
    });
  }

  Future<void> _sendCode({bool resend = false}) async {
    if (_busy || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      final info = await TdClient.shared.queryTo(
        resend
            ? {'@type': 'resendPhoneNumberCode', 'reason': null}
            : {
                '@type': 'sendPhoneNumberCode',
                'phone_number': widget.phoneNumber,
                'settings': null,
                'type': {
                  '@type': 'phoneNumberCodeTypeConfirmOwnership',
                  'hash': widget.hash,
                },
              },
        widget.clientId,
      );
      if (mounted && _sameAccount) _acceptCodeInfo(info);
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkCode() async {
    final code = _code.text.trim();
    if (_busy || code.isEmpty || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      await TdClient.shared.queryTo({
        '@type': 'checkPhoneNumberCode',
        'code': code,
      }, widget.clientId);
      if (!mounted) return;
      await confirmDialog(
        context,
        title: AppStringKeys.privacyCancelDeletionSuccessTitle,
        message: AppStringKeys.privacyCancelDeletionSuccessMessage,
        showCancel: false,
      );
      if (mounted) Navigator.of(context).maybePop();
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.background,
      body: Column(
        children: [
          NavHeader(
            title: AppStrings.t(AppStringKeys.privacyCancelDeletionTitle),
          ),
          Expanded(
            child: NavoPageContent(
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  Text(
                    AppStrings.t(AppStringKeys.privacyCancelDeletionMessage, {
                      'value1': widget.phoneNumber,
                    }),
                    style: AppTextStyle.bodyLarge(c.textSecondary),
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _code,
                    enabled: _sent && !_busy,
                    keyboardType: TextInputType.text,
                    autocorrect: false,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    decoration: InputDecoration(
                      labelText: AppStrings.t(
                        AppStringKeys.privacyCancelDeletionCode,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _checkCode(),
                  ),
                  const SizedBox(height: 18),
                  NavoGlassButton(
                    prominent: true,
                    onPressed: _sent && !_busy && _code.text.trim().isNotEmpty
                        ? _checkCode
                        : null,
                    child: Text(
                      AppStrings.t(AppStringKeys.privacyCancelDeletionConfirm),
                    ),
                  ),
                  if (!_sent && !_busy) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _sendCode,
                      child: Text(
                        AppStrings.t(AppStringKeys.privacyCancelDeletionResend),
                      ),
                    ),
                  ],
                  if (_canResend) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _sent && !_busy && _remaining == 0
                          ? () => _sendCode(resend: true)
                          : null,
                      child: Text(
                        _remaining > 0
                            ? AppStrings.t(
                                AppStringKeys.privacyCancelDeletionResendWait,
                                {'value1': _remaining},
                              )
                            : AppStrings.t(
                                AppStringKeys.privacyCancelDeletionResend,
                              ),
                      ),
                    ),
                  ],
                  if (_busy) const Center(child: NavoBusyIndicator()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
