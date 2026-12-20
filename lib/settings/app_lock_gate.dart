//
//  app_lock_gate.dart
//
//  Full-screen PIN pad overlay when App Lock is enabled and locked.
//  Lives above MaterialApp's Navigator (builder), so confirmations must be
//  in-tree — not showDialog.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../components/app_icons.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'app_lock_controller.dart';

class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLockController.shared.onLifecycle(state);
  }

  @override
  Widget build(BuildContext context) {
    final lock = context.watch<AppLockController>();
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (lock.enabled && lock.locked)
          const Positioned.fill(child: _AppLockPinPad()),
      ],
    );
  }
}

class _AppLockPinPad extends StatefulWidget {
  const _AppLockPinPad();

  @override
  State<_AppLockPinPad> createState() => _AppLockPinPadState();
}

class _AppLockPinPadState extends State<_AppLockPinPad> {
  String _pin = '';
  var _busy = false;
  var _confirmReset = false;

  void _append(String digit) {
    if (_busy || _confirmReset || _pin.length >= 12) return;
    HapticFeedback.selectionClick();
    setState(() => _pin += digit);
    if (_pin.length < 4) return;
    final ok = AppLockController.shared.verifyPin(_pin);
    if (ok) {
      _busy = true;
      return;
    }
    if (_pin.length >= 12) {
      _fail();
    }
  }

  void _backspace() {
    if (_busy || _confirmReset || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _fail() {
    HapticFeedback.heavyImpact();
    setState(() => _pin = '');
    showToast(context, AppStringKeys.appLockWrongPin);
  }

  Future<void> _resetAndSignOut() async {
    if (_busy) return;
    setState(() => _busy = true);
    final accounts = context.read<AccountStore>();
    final auth = context.read<AuthManager>();
    try {
      await accounts.logOutAllForAppLockReset(
        auth,
        iCloudAuthenticationReason: AppStrings.t(
          AppStringKeys.accountBackupICloudAuthReason,
        ),
      );
      await AppLockController.shared.disable();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return PopScope(
      canPop: false,
      child: Material(
        color: c.background,
        child: glassSurface(
          semantic: GlassSemantic.card,
          blur: GlassBlur.thin,
          enableBlur: false,
          borderRadius: BorderRadius.zero,
          child: SafeArea(
            child: _confirmReset
                ? _ForgotConfirm(
                    bottomInset: bottom,
                    busy: _busy,
                    onCancel: () => setState(() => _confirmReset = false),
                    onConfirm: () => unawaited(_resetAndSignOut()),
                  )
                : Column(
                    children: [
                      const Spacer(flex: 2),
                      Icon(
                        HeroAppIcons.lock.data,
                        size: 40,
                        color: context.colors.action,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        AppStringKeys.appLockEnterPin.l10n(context),
                        style: AppTextStyle.bodyLarge(
                          c.textPrimary,
                          weight: AppTextWeight.semibold,
                        ).copyWith(fontSize: 18),
                      ),
                      const SizedBox(height: 28),
                      _PinDots(length: _pin.length),
                      const Spacer(),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _pin = '';
                                _confirmReset = true;
                              }),
                        child: Text(
                          AppStringKeys.appLockForgotPin.l10n(context),
                          style: AppTextStyle.body(c.textSecondary),
                        ),
                      ),
                      const Spacer(),
                      Padding(
                        padding: EdgeInsets.fromLTRB(36, 0, 36, 12 + bottom),
                        child: _DigitPad(
                          onDigit: _append,
                          onBackspace: _backspace,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _ForgotConfirm extends StatelessWidget {
  const _ForgotConfirm({
    required this.bottomInset,
    required this.busy,
    required this.onCancel,
    required this.onConfirm,
  });

  final double bottomInset;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.fromLTRB(28, 24, 28, 24 + bottomInset),
      child: Column(
        children: [
          const Spacer(),
          Icon(HeroAppIcons.lock.data, size: 36, color: context.colors.danger),
          const SizedBox(height: 16),
          Text(
            AppStringKeys.appLockForgotPinTitle.l10n(context),
            textAlign: TextAlign.center,
            style: AppTextStyle.title(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Text(
            AppStringKeys.appLockForgotPinMessage.l10n(context),
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(
              c.textSecondary,
            ).copyWith(height: 1.35),
          ),
          const Spacer(),
          Row(
            children: [
              Expanded(
                child: _ActionButton(
                  label: AppStringKeys.countryPickerCancel.l10n(context),
                  onTap: busy ? null : onCancel,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _ActionButton(
                  label: AppStringKeys.appLockForgotPinConfirm.l10n(context),
                  destructive: true,
                  onTap: busy ? null : onConfirm,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final background = destructive ? context.colors.danger : c.searchFill;
    final foreground = destructive ? Colors.white : c.textPrimary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: AppTextStyle.body(
              foreground,
              weight: AppTextWeight.semibold,
            ),
          ),
        ),
      ),
    );
  }
}

class _PinDots extends StatelessWidget {
  const _PinDots({required this.length});
  final int length;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final shown = length.clamp(0, 8);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) const SizedBox(width: 14),
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < shown ? context.colors.action : Colors.transparent,
              border: Border.all(
                color: i < shown ? context.colors.action : c.textTertiary,
                width: 1.5,
              ),
            ),
          ),
        ],
        if (shown > 4) ...[
          const SizedBox(width: 10),
          Text(
            '·' * (shown - 4),
            style: AppTextStyle.display(
              context.colors.action,
            ).copyWith(height: 1),
          ),
        ],
      ],
    );
  }
}

class _DigitPad extends StatelessWidget {
  const _DigitPad({required this.onDigit, required this.onBackspace});

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget key(String label, {VoidCallback? onTap, Widget? child}) {
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Material(
            color: c.groupedBackground.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.card),
              onTap: onTap,
              child: SizedBox(
                height: 64,
                child: Center(
                  child:
                      child ??
                      Text(
                        label,
                        style: AppTextStyle.display(
                          c.textPrimary,
                          weight: AppTextWeight.medium,
                        ).copyWith(fontSize: AppTextSize.pageTitle),
                      ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(children: [for (final d in row) key(d, onTap: () => onDigit(d))]),
        Row(
          children: [
            const Spacer(),
            key('0', onTap: () => onDigit('0')),
            key(
              '',
              onTap: onBackspace,
              child: Icon(
                Icons.backspace_outlined,
                size: 26,
                color: c.textPrimary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
