//
//  contact_edit_view.dart
//
//  Unified contact editor aligned with official Android `ContactAddActivity`:
//  one page serves both "New Contact" and "Edit Contact". Fields are the
//  official set — avatar, first name, last name, read-only phone info,
//  optional "share my phone number" allowance, contact note — plus the
//  edit-mode extras: suggest birthday, suggest photo and delete contact.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/image_edit_view.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'contact_edit_models.dart';
import 'package:navo/components/navo_glass_components.dart';

class ContactEditView extends StatefulWidget {
  const ContactEditView({
    super.key,
    required this.userId,
    this.isNew = false,
    this.title,
  });

  final int userId;

  /// True for the "New Contact" flow (stranger profile); false edits an
  /// existing contact and shows the birthday / photo / delete rows.
  final bool isNew;
  final String? title;

  @override
  State<ContactEditView> createState() => _ContactEditViewState();
}

class _ContactEditViewState extends State<ContactEditView> {
  late final TextEditingController _firstName = TextEditingController();
  late final TextEditingController _lastName = TextEditingController();
  late final TextEditingController _note = TextEditingController();

  TdFileRef? _photo;
  String _phone = '';
  String _title = '';
  bool _needShare = false;
  bool _sharePhone = false;
  ContactBirthdate? _birthday;

  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        TelegramEntityStore.shared.getUser(widget.userId),
        TelegramEntityStore.shared.getUserFullInfo(widget.userId),
      ]);
      final user = results[0];
      final full = results[1];
      final firstName = user.str('first_name') ?? '';
      final lastName = user.str('last_name') ?? '';
      final fallback = widget.title ?? TDParse.userName(user);
      final nameParts = fallback.trim().split(RegExp(r'\s+'));
      final addFirst = nameParts.isEmpty ? '' : nameParts.first;
      final addLast = nameParts.length <= 1
          ? ''
          : nameParts.sublist(1).join(' ');
      if (!mounted) return;
      setState(() {
        _title = widget.isNew ? fallback : TDParse.userName(user);
        _firstName.text = widget.isNew ? addFirst : firstName;
        _lastName.text = widget.isNew ? addLast : lastName;
        _note.text = contactNote(full);
        _phone = user.str('phone_number') ?? '';
        _needShare = needPhoneException(full);
        _birthday = userBirthdate(full);
        _photo =
            TDParse.bigPhoto(full.obj('photo')) ??
            TDParse.bigPhoto(user.obj('profile_photo'));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showToast(context, '$e');
    }
  }

  bool get _canSuggestBirthday => !widget.isNew && _birthday == null;

  // -------------------------------------------------------------------------
  // Save (addContact re-import with the same phone).
  // -------------------------------------------------------------------------

  Future<void> _save() async {
    if (_saving || _loading) return;
    final firstName = _firstName.text.trim();
    if (firstName.isEmpty) {
      showToast(context, AppStringKeys.contactNameRequired);
      return;
    }
    setState(() => _saving = true);
    try {
      await TdClient.shared.query(
        TdRequestBuilders.addContact(
          userId: widget.userId,
          phoneNumber: _phone,
          firstName: firstName,
          lastName: _lastName.text.trim(),
          sharePhoneNumber: widget.isNew && _needShare && _sharePhone,
          note: _note.text,
        ),
      );
      if (!mounted) return;
      showToast(context, AppStringKeys.contactSaved);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, '$e');
    }
  }

  // -------------------------------------------------------------------------
  // Edit-mode extras.
  // -------------------------------------------------------------------------

  Future<void> _suggestBirthday() async {
    final initial = DateTime(DateTime.now().year - 18);
    final picked = await showGlassSheet<DateTime>(
      context: context,
      isScrollable: false,
      builder: (_) =>
          SizedBox(height: 300, child: _BirthdaySuggestSheet(initial: initial)),
    );
    if (picked == null || !mounted) return;
    try {
      await TdClient.shared.query(
        suggestUserBirthdateRequest(
          widget.userId,
          day: picked.day,
          month: picked.month,
          year: picked.year,
        ),
      );
      if (!mounted) return;
      showToast(context, AppStringKeys.contactSuggestBirthdaySent);
    } catch (e) {
      showToast(context, '$e');
    }
  }

  Future<void> _suggestPhoto() async {
    try {
      final img = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
      );
      if (img == null || !mounted) return;
      final edited = await openAvatarImageEditor(context, img.path);
      if (edited == null || !mounted) return;
      final file = File(edited);
      if (!await file.exists() || await file.length() == 0) {
        if (!mounted) return;
        showToast(context, AppStringKeys.contactSuggestPhotoFailed);
        return;
      }
      await TdClient.shared.query(
        suggestUserProfilePhotoRequest(widget.userId, edited),
      );
      if (!mounted) return;
      showToast(context, AppStringKeys.contactSuggestPhotoSent);
    } catch (e) {
      showToast(context, '$e');
    }
  }

  Future<void> _deleteContact() async {
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.contactDelete,
      message: AppStringKeys.contactDeleteConfirmMessage,
      confirmText: AppStringKeys.contactDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await TdClient.shared.query(removeContactsRequest(widget.userId));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      showToast(context, '$e');
    }
  }

  // -------------------------------------------------------------------------
  // Build.
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: widget.isNew
                  ? AppStrings.t(AppStringKeys.addContactSheetTitle)
                  : AppStrings.t(AppStringKeys.contactEditTitle),
              trailing: _saving
                  ? const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _save,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Text(
                          AppStrings.t(AppStringKeys.addMembersDone),
                          style: AppTextStyle.callout(
                            _loading ? c.textTertiary : AppTheme.brand,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xxl,
                          12,
                          AppSpacing.xxl,
                          32,
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Center(
                              child: PhotoAvatar(
                                title: _title.isEmpty ? '?' : _title,
                                photo: _photo,
                                size: 88,
                              ),
                            ),
                          ),
                          SettingsCard(
                            children: [
                              _fieldEditor(
                                context,
                                label: AppStrings.t(
                                  AppStringKeys.loginFirstName,
                                ),
                                controller: _firstName,
                                maxLength: 64,
                              ),
                              _fieldEditor(
                                context,
                                label: AppStrings.t(
                                  AppStringKeys.loginLastNameOptional,
                                ),
                                controller: _lastName,
                                maxLength: 64,
                              ),
                              _phoneRow(context),
                              if (widget.isNew && _needShare)
                                _shareRow(context),
                              _fieldEditor(
                                context,
                                label: AppStrings.t(
                                  AppStringKeys.addContactSheetNote,
                                ),
                                controller: _note,
                                maxLines: 3,
                                maxLength: 4096,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              AppStrings.t(AppStringKeys.contactNoteInfo),
                              style: AppTextStyle.footnote(c.textSecondary),
                            ),
                          ),
                          if (!widget.isNew) ...[
                            const SizedBox(height: AppSpacing.lg),
                            _extraSection(context),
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

  Widget _fieldEditor(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    int maxLines = 1,
    int? maxLength,
  }) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        maxLength: maxLength,
        style: AppTextStyle.body(c.textPrimary),
        cursorColor: AppTheme.brand,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: AppTextStyle.callout(c.textSecondary),
          counterText: '',
          border: InputBorder.none,
        ),
      ),
    );
  }

  Widget _phoneRow(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              AppStrings.t(AppStringKeys.editProfilePhone),
              style: AppTextStyle.callout(c.textSecondary),
            ),
          ),
          Text(
            _phone.trim().isEmpty
                ? AppStrings.t(AppStringKeys.addContactPhoneHidden)
                : TDParse.formatPhone(_phone),
            style: AppTextStyle.body(c.textPrimary),
          ),
        ],
      ),
    );
  }

  Widget _shareRow(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              AppStrings.t(AppStringKeys.addContactSharePhone),
              style: AppTextStyle.body(c.textPrimary),
            ),
          ),
          NavoGlassSwitch(
            value: _sharePhone,
            activeColor: AppTheme.brand,
            onChanged: (v) => setState(() => _sharePhone = v),
          ),
        ],
      ),
    );
  }

  Widget _extraSection(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsCard(
          children: [
            if (_canSuggestBirthday)
              SettingsRow(
                title: AppStrings.t(AppStringKeys.contactSuggestBirthday),
                leading: Padding(
                  padding: const EdgeInsets.only(left: 14),
                  child: AppIcon(
                    HeroAppIcons.star,
                    size: 20,
                    color: c.textSecondary,
                  ),
                ),
                onTap: () => unawaited(_suggestBirthday()),
              ),
            SettingsRow(
              title: AppStrings.t(AppStringKeys.contactSuggestPhoto),
              leading: Padding(
                padding: const EdgeInsets.only(left: 14),
                child: AppIcon(
                  HeroAppIcons.image,
                  size: 20,
                  color: c.textSecondary,
                ),
              ),
              onTap: () => unawaited(_suggestPhoto()),
            ),
            SettingsRow(
              title: AppStrings.t(AppStringKeys.contactDelete),
              leading: const Padding(
                padding: EdgeInsets.only(left: 14),
                child: AppIcon(
                  HeroAppIcons.trash,
                  size: 20,
                  color: Colors.redAccent,
                ),
              ),
              onTap: () => unawaited(_deleteContact()),
            ),
          ],
        ),
      ],
    );
  }
}

/// Compact Cupertino date sheet for the "suggest birthday" flow.
class _BirthdaySuggestSheet extends StatefulWidget {
  const _BirthdaySuggestSheet({required this.initial});

  final DateTime initial;

  @override
  State<_BirthdaySuggestSheet> createState() => _BirthdaySuggestSheetState();
}

class _BirthdaySuggestSheetState extends State<_BirthdaySuggestSheet> {
  late DateTime _date = widget.initial;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    AppStrings.t(AppStringKeys.countryPickerCancel),
                    style: AppTextStyle.callout(c.textSecondary),
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(_date),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    AppStrings.t(AppStringKeys.accentColorPickerSave),
                    style: AppTextStyle.callout(
                      AppTheme.brand,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Expanded(
            child: CupertinoDatePicker(
              mode: CupertinoDatePickerMode.date,
              initialDateTime: widget.initial,
              minimumDate: DateTime(1900),
              maximumDate: DateTime.now(),
              onDateTimeChanged: (v) => _date = v,
            ),
          ),
        ],
      ),
    );
  }
}
