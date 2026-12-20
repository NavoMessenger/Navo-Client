//
//  app_lock_view.dart
//
//  Settings UI for App Lock + optional decoy PIN.
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'app_lock_controller.dart';

class AppLockView extends StatelessWidget {
  const AppLockView({super.key});

  Future<void> _onEnableChanged(
    BuildContext context,
    AppLockController lock,
    bool value,
  ) async {
    if (lock.decoyMode) return;
    if (value) {
      final pin = await _promptNewPin(context);
      if (pin == null || !context.mounted) return;
      await lock.setPin(pin);
      if (context.mounted) {
        showToast(context, AppStringKeys.appLockUnlocked);
      }
      return;
    }
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.appLockTitle,
      destructive: true,
    );
    if (ok != true || !context.mounted) return;
    await lock.disable();
  }

  Future<void> _changePin(BuildContext context, AppLockController lock) async {
    if (lock.decoyMode) return;
    final pin = await _promptNewPin(context);
    if (pin == null || !context.mounted) return;
    await lock.setPin(pin);
    if (context.mounted) {
      showToast(context, AppStringKeys.appLockUnlocked);
    }
  }

  Future<void> _onDecoyChanged(
    BuildContext context,
    AppLockController lock,
    bool value,
  ) async {
    if (lock.decoyMode) return;
    if (!value) {
      await lock.setDecoyPin(null);
      return;
    }
    final pin = await _promptPin(
      context,
      title: AppStringKeys.appLockDecoyTitle,
      hint: AppStringKeys.appLockEnterPin,
    );
    if (pin == null || !context.mounted) return;
    final ok = await lock.setDecoyPin(pin);
    if (!ok && context.mounted) {
      showToast(context, AppStringKeys.appLockWrongPin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final lock = context.watch<AppLockController>();
    // Decoy session pretends app lock is off and hides decoy controls.
    final decoy = lock.decoyMode;
    final showEnabled = decoy ? false : lock.enabled;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            const NavHeader(title: AppStringKeys.appLockTitle),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    AppSpacing.xl,
                    AppSpacing.xxl,
                    AppSpacing.section,
                  ),
                  children: [
                    SettingsCard.rows(
                      children: [
                        SettingsSwitchRow(
                          title: AppStringKeys.appLockEnable,
                          value: showEnabled,
                          onChanged: (value) =>
                              _onEnableChanged(context, lock, value),
                        ),
                        if (showEnabled) ...[
                          const InsetDivider(leadingInset: 16),
                          SettingsRow(
                            title: AppStringKeys.appLockChangePin,
                            onTap: () => _changePin(context, lock),
                          ),
                        ],
                      ],
                    ),
                    if (showEnabled) ...[
                      const SizedBox(height: 20),
                      SettingsCard.rows(
                        children: [
                          SettingsSwitchRow(
                            title: AppStringKeys.appLockDecoyTitle,
                            value: lock.hasDecoyPin,
                            onChanged: (value) =>
                                _onDecoyChanged(context, lock, value),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                        child: Text(
                          AppStringKeys.appLockDecoyHint.l10n(context),
                          style: AppTextStyle.caption(
                            c.textTertiary,
                          ).copyWith(height: 1.35),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> _promptNewPin(BuildContext context) async {
  final first = await _promptPin(
    context,
    title: AppStringKeys.appLockSetPin,
    hint: AppStringKeys.appLockEnterPin,
  );
  if (first == null || !context.mounted) return null;
  final second = await _promptPin(
    context,
    title: AppStringKeys.appLockConfirmPin,
    hint: AppStringKeys.appLockConfirmPin,
  );
  if (second == null || !context.mounted) return null;
  if (first != second) {
    showToast(context, AppStringKeys.appLockMismatch);
    return null;
  }
  return first;
}

Future<String?> _promptPin(
  BuildContext context, {
  required String title,
  required String hint,
}) async {
  final controller = TextEditingController();
  final result = await showGlassDialog<String>(
    context: context,
    title: title,
    content: TextField(
      controller: controller,
      autofocus: true,
      obscureText: true,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(12),
      ],
      textAlign: TextAlign.center,
      style: AppTextStyle.display(
        context.colors.textPrimary,
      ).copyWith(letterSpacing: 6),
      cursorColor: context.colors.action,
      decoration: InputDecoration(
        hintText: hint.l10n(context),
        hintStyle: AppTextStyle.body(
          context.colors.textTertiary,
        ).copyWith(letterSpacing: 0),
        filled: true,
        fillColor: context.colors.groupedBackground.withValues(alpha: 0.7),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
      onSubmitted: (value) {
        if (AppLockController.isValidPin(value)) {
          Navigator.of(context).pop(value);
        }
      },
    ),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStringKeys.countryPickerCancel.l10n(ctx),
        onTap: () => Navigator.of(ctx).pop(),
      ),
      glassDialogAction(
        label: AppStringKeys.confirmOk.l10n(ctx),
        emphasized: true,
        onTap: () {
          final value = controller.text.trim();
          if (!AppLockController.isValidPin(value)) {
            showToast(ctx, AppStringKeys.appLockWrongPin);
            return;
          }
          Navigator.of(ctx).pop(value);
        },
      ),
    ],
  );
  controller.dispose();
  return result;
}
