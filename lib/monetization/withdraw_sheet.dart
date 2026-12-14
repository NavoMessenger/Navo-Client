//
//  withdraw_sheet.dart
//
//  Earnings withdrawal dialog backed by the shared package glass dialog.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/confirm_dialog.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

Future<({int amount, String password})?> showWithdrawSheet({
  required BuildContext context,
  required String title,
  required int available,
  required bool allowAmount,
}) {
  final formKey = GlobalKey<_WithdrawFormState>();
  return showGlassDialog<({int amount, String password})>(
    context: context,
    title: title,
    content: _WithdrawForm(
      key: formKey,
      available: available,
      allowAmount: allowAmount,
    ),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(ctx).pop(),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.monetizationWithdraw),
        emphasized: true,
        onTap: () {
          final result = formKey.currentState?.submit();
          if (result != null) Navigator.of(ctx).pop(result);
        },
      ),
    ],
  );
}

class _WithdrawForm extends StatefulWidget {
  const _WithdrawForm({
    super.key,
    required this.available,
    required this.allowAmount,
  });

  final int available;
  final bool allowAmount;

  @override
  State<_WithdrawForm> createState() => _WithdrawFormState();
}

class _WithdrawFormState extends State<_WithdrawForm> {
  late final TextEditingController _amount;
  final TextEditingController _password = TextEditingController();
  String? _amountError, _passwordError;
  final _amountFocus = FocusNode();
  final _passwordFocus = FocusNode();

  InputDecoration _decoration(
    String label,
    IconData icon,
    String? error, {
    String? hint,
  }) => InputDecoration(
    labelText: label,
    hintText: hint,
    errorText: error,
    errorMaxLines: 4,
    prefixIcon: Icon(icon),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.control),
    ),
  );

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(text: '${widget.available}');
  }

  @override
  void dispose() {
    _amountFocus.dispose();
    _passwordFocus.dispose();
    _amount.dispose();
    _password.dispose();
    super.dispose();
  }

  int get _amountValue => int.tryParse(_amount.text.trim()) ?? 0;

  ({int amount, String password})? submit() {
    final amount = widget.allowAmount ? _amountValue : widget.available;
    if (widget.allowAmount && (amount <= 0 || amount > widget.available)) {
      setState(() {
        _amountError = AppStrings.t(AppStringKeys.monetizationWithdrawExceeds);
      });
      _amountFocus.requestFocus();
      return null;
    }
    if (_password.text.isEmpty) {
      setState(() {
        _passwordError = AppStrings.t(
          AppStringKeys.monetizationWithdrawPasswordRequired,
        );
      });
      _passwordFocus.requestFocus();
      return null;
    }
    return (amount: amount, password: _password.text);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.allowAmount) ...[
          TextField(
            focusNode: _amountFocus,
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (_amountError != null) setState(() => _amountError = null);
            },
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: _decoration(
              AppStrings.t(AppStringKeys.monetizationWithdrawAmountHint),
              Icons.payments_outlined,
              _amountError,
              hint: '${widget.available}',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        TextField(
          controller: _password,
          focusNode: _passwordFocus,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_passwordError != null) setState(() => _passwordError = null);
          },
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: _decoration(
            AppStrings.t(AppStringKeys.monetizationWithdrawPasswordHint),
            Icons.lock_outline_rounded,
            _passwordError,
          ),
        ),
      ],
    );
  }
}
