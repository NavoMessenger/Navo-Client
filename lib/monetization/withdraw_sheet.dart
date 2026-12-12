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
  String? _error;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(text: '${widget.available}');
  }

  @override
  void dispose() {
    _amount.dispose();
    _password.dispose();
    super.dispose();
  }

  int get _amountValue => int.tryParse(_amount.text.trim()) ?? 0;

  ({int amount, String password})? submit() {
    final amount = widget.allowAmount ? _amountValue : widget.available;
    if (widget.allowAmount && (amount <= 0 || amount > widget.available)) {
      setState(() {
        _error = AppStrings.t(AppStringKeys.monetizationWithdrawExceeds);
      });
      return null;
    }
    if (_password.text.isEmpty) {
      setState(() {
        _error = AppStrings.t(AppStringKeys.monetizationWithdrawPasswordRequired);
      });
      return null;
    }
    return (amount: amount, password: _password.text);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.allowAmount)
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
            ],
            decoration: InputDecoration(
              labelText: AppStrings.t(
                AppStringKeys.monetizationWithdrawAmountHint,
              ),
              hintText: '${widget.available}',
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _password,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: AppStrings.t(
              AppStringKeys.monetizationWithdrawPasswordHint,
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(const Color(0xFFFF3B30)),
          ),
        ],
      ],
    );
  }
}
