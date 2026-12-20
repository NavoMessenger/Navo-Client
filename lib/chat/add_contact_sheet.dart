//
//  add_contact_sheet.dart
//
//  Official-style “New Contact” sheet for stranger DMs (addContact).
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../contacts/contact_edit_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import 'chat_view_model.dart';

Future<void> showAddContactSheet(
  BuildContext context, {
  required ChatViewModel vm,
}) {
  return showGlassSheet<void>(
    context: context,
    builder: (ctx) {
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _AddContactSheet(vm: vm),
      );
    },
  );
}

class _AddContactSheet extends StatefulWidget {
  const _AddContactSheet({required this.vm});

  final ChatViewModel vm;

  @override
  State<_AddContactSheet> createState() => _AddContactSheetState();
}

class _AddContactSheetState extends State<_AddContactSheet> {
  late final TextEditingController _firstName;
  late final TextEditingController _lastName;
  late final TextEditingController _note;
  bool _sharePhone = false;
  bool _saving = false;
  // 官方仅在 need_phone_number_privacy_exception 时显示分享开关；读取失败时
  // 保持现状（显示）作为兜底。
  bool _needShare = true;

  @override
  void initState() {
    super.initState();
    final parts = widget.vm.peerTitle.trim().split(RegExp(r'\s+'));
    final first = parts.isEmpty ? '' : parts.first;
    final last = parts.length <= 1 ? '' : parts.sublist(1).join(' ');
    _firstName = TextEditingController(text: first);
    _lastName = TextEditingController(text: last);
    _note = TextEditingController();
    unawaited(_loadNeedShare());
  }

  Future<void> _loadNeedShare() async {
    final uid = widget.vm.peerUserId;
    if (uid == null) return;
    try {
      final full = await TelegramEntityStore.shared.getUserFullInfo(uid);
      if (!mounted) return;
      setState(() => _needShare = needPhoneException(full));
    } catch (_) {
      // 兜底：保持显示分享开关。
    }
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.vm.actionBarAddContact(
        firstName: _firstName.text.trim(),
        lastName: _lastName.text.trim(),
        sharePhoneNumber: _sharePhone,
        note: _note.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStringKeys.addContactFailed.l10n(context))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;

    final fieldFill = glassFieldFill(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 10, 16, 12 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const SizedBox(width: 48),
                Expanded(
                  child: Text(
                    AppStringKeys.addContactSheetTitle.l10n(context),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: NavoGlassIconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(NavoGlyph.xmark, color: c.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            PhotoAvatar(
              title: widget.vm.peerTitle,
              photo: widget.vm.peerPhoto,
              size: 72,
            ),
            const SizedBox(height: 18),
            _field(
              controller: _firstName,
              placeholder: AppStringKeys.loginFirstName.l10n(context),
              fill: fieldFill,
            ),
            const SizedBox(height: 10),
            _field(
              controller: _lastName,
              placeholder: AppStringKeys.loginLastNameOptional.l10n(context),
              fill: fieldFill,
            ),
            const SizedBox(height: 10),
            _phoneHiddenRow(c, fieldFill),
            const SizedBox(height: 14),
            Text(
              AppStringKeys.addContactSheetHint.l10n(context),
              style: AppTextStyle.footnote(
                c.textSecondary,
              ).copyWith(height: 1.35),
            ),
            const SizedBox(height: 14),
            if (_needShare) _sharePhoneRow(c, fieldFill),
            const SizedBox(height: 10),
            _field(
              controller: _note,
              placeholder: AppStringKeys.addContactSheetNote.l10n(context),
              fill: fieldFill,
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: NavoGlassButton(
                prominent: true,
                onPressed: _saving ? null : () => unawaited(_submit()),
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        AppStringKeys.addMembersDone.l10n(context),
                        style: const TextStyle(
                          fontSize: AppTextSize.bodyLarge,
                          fontWeight: AppTextWeight.semibold,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String placeholder,
    required Color fill,
  }) {
    final c = context.colors;
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.next,
      style: AppTextStyle.bodyLarge(c.textPrimary),
      decoration: InputDecoration(
        hintText: placeholder,
        hintStyle: TextStyle(color: glassFieldHintColor(context)),
        filled: true,
        fillColor: fill,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _phoneHiddenRow(AppColors c, Color fill) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        children: [
          Text(
            AppStringKeys.editProfilePhone.l10n(context),
            style: AppTextStyle.bodyLarge(c.textPrimary),
          ),
          const Spacer(),
          Text(
            AppStringKeys.addContactPhoneHidden.l10n(context),
            style: AppTextStyle.bodyLarge(c.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _sharePhoneRow(AppColors c, Color fill) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              AppStringKeys.addContactSharePhone.l10n(context),
              style: AppTextStyle.body(c.textPrimary),
            ),
          ),
          NavoGlassSwitch(
            value: _sharePhone,
            onChanged: (v) => setState(() => _sharePhone = v),
          ),
        ],
      ),
    );
  }
}
