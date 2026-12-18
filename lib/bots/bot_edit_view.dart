//
//  bot_edit_view.dart
//
//  Native bot editor aligned with official Android `ChatEditActivity` and the
//  TDLib 1.8.65 owner-editable method set (gated by
//  `userTypeBot.can_be_edited`): profile photo, name, about (short
//  description), long description and usernames are edited natively.
//  Commands / media previews / remaining BotFather settings open as t.me
//  deep links — TDLib has no user-session API for them
//  (`setCommands`/`setMenuButton` are bot-session-only).
//

import 'package:navo/components/page_layout.dart';
import 'package:navo/components/section_label.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../ads/owner_ad_slots_view.dart';
import '../chat/image_edit_view.dart';
import '../chat/link_handler.dart';
import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'bot_edit_models.dart';
import 'package:navo/app/navo_router.dart';

class BotEditView extends StatefulWidget {
  const BotEditView({
    super.key,
    required this.userId,
    this.title,
    this.ownerAdEntry,
  });

  final int userId;
  final String? title;
  final OwnerAdEntry? ownerAdEntry;

  @override
  State<BotEditView> createState() => _BotEditViewState();
}

class _BotEditViewState extends State<BotEditView> {
  late final TextEditingController _nameController = TextEditingController();
  late final TextEditingController _aboutController = TextEditingController();
  late final TextEditingController _descriptionController =
      TextEditingController();

  String _originalName = '';
  String _originalAbout = '';
  String _originalDescription = '';

  TdFileRef? _photo;
  String? _photoFallbackPath;
  List<String> _usernames = const [];
  List<String> _disabledUsernames = const [];
  BotInfoFields _info = const BotInfoFields();
  String _title = '';

  bool _loading = true;
  bool _saving = false;
  bool _photoBusy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _nameController.dispose();
    _aboutController.dispose();
    _descriptionController.dispose();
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
      final names = botUsernames(user);
      final info = botInfoFields(full);
      if (!mounted) return;
      setState(() {
        _title = widget.title ?? TDParse.userName(user);
        _nameController.text = user.str('first_name') ?? '';
        _aboutController.text = info.shortDescription;
        _descriptionController.text = info.description;
        _originalName = _nameController.text;
        _originalAbout = _aboutController.text;
        _originalDescription = _descriptionController.text;
        _usernames = List.of(names.active);
        _disabledUsernames = List.of(names.disabled);
        _info = info;
        _photo =
            TDParse.bigPhoto(full.obj('photo')) ??
            TDParse.bigPhoto(user.obj('profile_photo'));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _title = widget.title ?? '';
      });
      showToast(context, '$e');
    }
  }

  String get _primaryUsername => _usernames.isNotEmpty ? _usernames.first : '';

  // -------------------------------------------------------------------------
  // Save name / about / long description.
  // -------------------------------------------------------------------------

  Future<void> _save() async {
    if (_saving || _loading) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      showToast(context, AppStringKeys.botEditNameRequired);
      return;
    }
    setState(() => _saving = true);
    String? firstError;
    final changed = <(String, String, Map<String, dynamic>)>[
      if (name != _originalName)
        ('name', name, botSetNameRequest(widget.userId, name)),
      if (_aboutController.text != _originalAbout)
        (
          'about',
          _aboutController.text,
          botSetShortDescriptionRequest(widget.userId, _aboutController.text),
        ),
      if (_descriptionController.text != _originalDescription)
        (
          'description',
          _descriptionController.text,
          botSetDescriptionRequest(widget.userId, _descriptionController.text),
        ),
    ];
    for (final (field, value, request) in changed) {
      try {
        await TdClient.shared.query(request);
        switch (field) {
          case 'name':
            _originalName = value;
          case 'about':
            _originalAbout = value;
          case 'description':
            _originalDescription = value;
        }
      } catch (e) {
        firstError ??= '$e';
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (firstError == null) {
      showToast(context, AppStringKeys.botEditSaved);
    } else {
      showToast(context, firstError);
    }
  }

  // -------------------------------------------------------------------------
  // Profile photo.
  // -------------------------------------------------------------------------

  Future<void> _changePhoto() async {
    if (_photoBusy) return;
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
        showToast(context, AppStringKeys.botEditPhotoFailed);
        return;
      }
      setState(() => _photoBusy = true);
      await TdClient.shared.query(
        botSetProfilePhotoRequest(widget.userId, photoPath: edited),
      );
      if (!mounted) return;
      setState(() {
        _photoBusy = false;
        _photoFallbackPath = edited;
      });
      showToast(context, AppStringKeys.botEditPhotoUpdated);
    } catch (e) {
      if (mounted) setState(() => _photoBusy = false);
      showToast(context, '$e');
    }
  }

  Future<void> _changeVideoPhoto() async {
    if (_photoBusy) return;
    try {
      final video = await ImagePicker().pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 10),
      );
      if (video == null || !mounted) return;
      final file = File(video.path);
      if (!await file.exists() || await file.length() == 0) {
        if (!mounted) return;
        showToast(context, AppStringKeys.botEditPhotoFailed);
        return;
      }
      setState(() => _photoBusy = true);
      await TdClient.shared.query(
        botSetProfilePhotoRequest(widget.userId, videoPath: video.path),
      );
      if (!mounted) return;
      setState(() {
        _photoBusy = false;
        _photoFallbackPath = video.path;
      });
      showToast(context, AppStringKeys.botEditPhotoUpdated);
    } catch (e) {
      if (mounted) setState(() => _photoBusy = false);
      showToast(context, '$e');
    }
  }

  Future<void> _removePhoto() async {
    if (_photoBusy || (_photo == null && _photoFallbackPath == null)) return;
    setState(() => _photoBusy = true);
    try {
      await TdClient.shared.query(botSetProfilePhotoRequest(widget.userId));
      if (!mounted) return;
      setState(() {
        _photoBusy = false;
        _photo = null;
        _photoFallbackPath = null;
      });
      showToast(context, AppStringKeys.botEditPhotoUpdated);
    } catch (e) {
      if (mounted) setState(() => _photoBusy = false);
      showToast(context, '$e');
    }
  }

  // -------------------------------------------------------------------------
  // Usernames.
  // -------------------------------------------------------------------------

  Future<void> _toggleUsername(String username, bool active) async {
    try {
      await TdClient.shared.query(
        botToggleUsernameRequest(widget.userId, username, isActive: active),
      );
      if (!mounted) return;
      setState(() {
        if (active) {
          _usernames = [..._usernames, username];
          _disabledUsernames = _disabledUsernames
              .where((u) => u != username)
              .toList();
        } else {
          _usernames = _usernames.where((u) => u != username).toList();
          _disabledUsernames = [..._disabledUsernames, username];
        }
      });
    } catch (e) {
      showToast(context, '$e');
    }
  }

  Future<void> _moveUsername(int index, int delta) async {
    final target = index + delta;
    if (target < 0 || target >= _usernames.length) return;
    final reordered = List.of(_usernames);
    final item = reordered.removeAt(index);
    reordered.insert(target, item);
    try {
      await TdClient.shared.query(
        botReorderUsernamesRequest(widget.userId, reordered),
      );
      if (!mounted) return;
      setState(() => _usernames = reordered);
    } catch (e) {
      showToast(context, '$e');
    }
  }

  // -------------------------------------------------------------------------
  // BotFather deep links.
  // -------------------------------------------------------------------------

  void _openBotFather([String? section]) {
    unawaited(openLink(context, botFatherDeepLink(_primaryUsername, section)));
  }

  void _openMediaPreviews() {
    final link = _info.editDescriptionMediaLink;
    if (link != null) {
      unawaited(openLink(context, link));
    } else {
      _openBotFather();
    }
  }

  // -------------------------------------------------------------------------
  // Build.
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: _title.isNotEmpty
                  ? _title
                  : AppStrings.t(AppStringKeys.botEditTitle),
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
                          AppStrings.t(AppStringKeys.botEditSave),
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
                          _avatarSection(context),
                          const SizedBox(height: AppSpacing.lg),
                          _textFieldsSection(context),
                          const SizedBox(height: AppSpacing.lg),
                          _usernamesSection(context),
                          const SizedBox(height: AppSpacing.lg),
                          if (widget.ownerAdEntry != null) ...[
                            _ownerAdsSection(context),
                            const SizedBox(height: AppSpacing.lg),
                          ],
                          _botFatherSection(context),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String label) => NavoSectionLabel(
    title: Text(AppStrings.t(label)),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _ownerAdsSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, AppStringKeys.ownerAdsTitle),
        SettingsCard.rows(
          children: [
            SettingsRow(
              title: AppStrings.t(AppStringKeys.ownerAdsTitle),
              onTap: () => NavoRouter.pushPage<void>(
                context,
                OwnerAdSlotsView(
                  chatId: widget.ownerAdEntry!.chatId,
                  title: widget.title ?? '',
                  ownerTg: widget.ownerAdEntry!.ownerTg,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _avatarSection(BuildContext context) {
    final c = context.colors;
    final canRemove = _photo != null || _photoFallbackPath != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, AppStringKeys.botEditChangePhoto),
        SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: PhotoAvatar(
                  title: _title.isEmpty ? '?' : _title,
                  photo: _photo,
                  fallbackPath: _photoFallbackPath,
                  size: 88,
                ),
              ),
            ),
            _photoRow(
              context,
              icon: HeroAppIcons.image,
              title: AppStringKeys.botEditChangePhoto,
              onTap: _changePhoto,
            ),
            _photoRow(
              context,
              icon: HeroAppIcons.video,
              title: AppStringKeys.botEditChangeVideoPhoto,
              onTap: _changeVideoPhoto,
            ),
            if (canRemove)
              _photoRow(
                context,
                icon: HeroAppIcons.trash,
                title: AppStringKeys.botEditRemovePhoto,
                destructive: true,
                onTap: _removePhoto,
              ),
            if (_photoBusy)
              Padding(
                padding: const EdgeInsets.all(10),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _photoRow(
    BuildContext context, {
    required AppIconData icon,
    required String title,
    required VoidCallback onTap,
    bool destructive = false,
  }) {
    final c = context.colors;
    return NavigationRow(
      onTap: _photoBusy ? null : onTap,
      minHeight: 48,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      leading: AppIcon(icon, size: 20, color: c.textSecondary),
      title: Text(
        AppStrings.t(title),
        style: AppTextStyle.body(
          destructive ? Colors.redAccent : c.textPrimary,
        ),
      ),
      showChevron: !_photoBusy,
    );
  }

  Widget _textFieldsSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, AppStringKeys.botEditName),
        SettingsCard(
          children: [
            _fieldEditor(
              context,
              label: AppStrings.t(AppStringKeys.botEditName),
              controller: _nameController,
              maxLength: 64,
            ),
            _fieldEditor(
              context,
              label: AppStrings.t(AppStringKeys.botEditAbout),
              controller: _aboutController,
              maxLines: 2,
              maxLength: 512,
            ),
            _fieldEditor(
              context,
              label: AppStrings.t(AppStringKeys.botEditDescription),
              controller: _descriptionController,
              maxLines: 4,
              maxLength: 4096,
            ),
          ],
        ),
      ],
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

  Widget _usernamesSection(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, AppStringKeys.botEditUsernames),
        SettingsCard(
          children: [
            if (_usernames.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  AppStrings.t(AppStringKeys.botEditNoUsernames),
                  style: AppTextStyle.caption(c.textSecondary),
                ),
              ),
            for (var i = 0; i < _usernames.length; i++)
              _usernameRow(context, i),
            if (_disabledUsernames.isNotEmpty) ...[
              const SizedBox(height: 6),
              for (final username in _disabledUsernames)
                _usernameRow(context, -1, username: username),
            ],
          ],
        ),
      ],
    );
  }

  Widget _usernameRow(BuildContext context, int index, {String? username}) {
    final c = context.colors;
    final active = username == null;
    final name = username ?? _usernames[index];
    final isPrimary = active && index == 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'navo.social/$name',
                  style: AppTextStyle.body(c.textPrimary).copyWith(
                    fontWeight: isPrimary ? AppTextWeight.semibold : null,
                  ),
                ),
                if (isPrimary)
                  Text(
                    AppStrings.t(AppStringKeys.botEditPrimary),
                    style: AppTextStyle.caption(AppTheme.brand),
                  ),
              ],
            ),
          ),
          if (active && !isPrimary)
            _moveIcon(context, name, index, -1, HeroAppIcons.arrowUp),
          if (active && !isPrimary)
            _moveIcon(context, name, index, 1, HeroAppIcons.arrowDown),
          if (active && !isPrimary)
            NavoGlassSwitch(
              value: true,
              activeColor: AppTheme.brand,
              onChanged: (v) => unawaited(_toggleUsername(name, false)),
            )
          else if (!active)
            NavoGlassSwitch(
              value: false,
              activeColor: AppTheme.brand,
              onChanged: (v) => unawaited(_toggleUsername(name, true)),
            ),
        ],
      ),
    );
  }

  Widget _moveIcon(
    BuildContext context,
    String username,
    int index,
    int delta,
    AppIconData icon,
  ) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(_moveUsername(index, delta)),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: AppIcon(icon, size: 18, color: c.textSecondary),
      ),
    );
  }

  Widget _botFatherSection(BuildContext context) {
    final c = context.colors;
    final commandsLink =
        _info.editCommandsLink ??
        botFatherDeepLink(_primaryUsername, 'commands');
    final settingsLink =
        _info.editSettingsLink ?? botFatherDeepLink(_primaryUsername);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, AppStringKeys.botEditBotFather),
        SettingsCard.rows(
          children: [
            SettingsRow(
              title: AppStrings.t(AppStringKeys.botEditCommands),
              leading: Padding(
                padding: const EdgeInsets.only(left: 14),
                child: AppIcon(
                  HeroAppIcons.at,
                  size: 20,
                  color: c.textSecondary,
                ),
              ),
              onTap: () => unawaited(openLink(context, commandsLink)),
            ),
            if (_info.hasMediaPreviews)
              SettingsRow(
                title: AppStrings.t(AppStringKeys.botEditMediaPreviews),
                leading: Padding(
                  padding: const EdgeInsets.only(left: 14),
                  child: AppIcon(
                    HeroAppIcons.image,
                    size: 20,
                    color: c.textSecondary,
                  ),
                ),
                onTap: _openMediaPreviews,
              ),
            SettingsRow(
              title: AppStrings.t(AppStringKeys.botEditBotFatherSettings),
              leading: Padding(
                padding: const EdgeInsets.only(left: 14),
                child: AppIcon(
                  HeroAppIcons.gear,
                  size: 20,
                  color: c.textSecondary,
                ),
              ),
              onTap: () => unawaited(openLink(context, settingsLink)),
            ),
          ],
        ),
      ],
    );
  }
}
