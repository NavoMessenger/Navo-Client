//
//  edit_profile_view.dart
//
//  编辑资料 — avatar + name / username / phone / birthday / bio / personal
//  channel / name & profile accent colors, loaded from getMe/getUserFullInfo
//  and saved back via setName / setUsername / setBirthdate / setBio /
//  setPersonalChat / setAccentColor / setProfileAccentColor.
//

import 'package:navo/components/page_layout.dart';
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
import '../premium/premium_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'accent_color_picker_view.dart';
import 'edit_field_view.dart';
import 'local_peer_style_settings_view.dart';
import 'peer_color_settings_view.dart';
import 'personal_channel_picker_view.dart';
import 'package:navo/app/navo_router.dart';

class EditProfileView extends StatefulWidget {
  const EditProfileView({super.key, this.showBackButton = true});

  /// When false (desktop split detail), hide the back control — the list pane
  /// stays visible beside this page.
  final bool showBackButton;

  @override
  State<EditProfileView> createState() => _EditProfileViewState();
}

enum _AvatarKind { static, animated }

class _EditProfileViewState extends State<EditProfileView> {
  final TdClient _client = TdClient.shared;
  String _firstName = '';
  String _lastName = '';
  PeerUsernames _names = const PeerUsernames();
  String _bio = '';
  String _phone = '';
  int _accentColorId = 0;
  int _profileAccentColorId = -1;
  int _personalChatId = 0;
  String _personalChannelTitle = '';
  int? _bDay, _bMonth, _bYear;
  TdFileRef? _photo;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = await _client.query({'@type': 'getMe'});
      final uid = me.int64('id');
      _firstName = me.str('first_name') ?? '';
      _lastName = me.str('last_name') ?? '';
      _names = PeerUsernames.fromPeer(me);
      _phone = me.str('phone_number') ?? '';
      _accentColorId = me.integer('accent_color_id') ?? 0;
      _profileAccentColorId = me.integer('profile_accent_color_id') ?? -1;
      _photo = TDParse.smallPhoto(me.obj('profile_photo'));
      await PremiumStatus.shared.ensureStarted();
      if (uid != null) {
        final full = await _client.query({
          '@type': 'getUserFullInfo',
          'user_id': uid,
        });
        _bio = full.obj('bio')?.str('text') ?? '';
        final bd = full.obj('birthdate');
        if (bd != null) {
          _bDay = bd.integer('day');
          _bMonth = bd.integer('month');
          final y = bd.integer('year') ?? 0;
          _bYear = y == 0 ? null : y;
        }
        _personalChatId = full.int64('personal_chat_id') ?? 0;
        if (_personalChatId != 0) {
          try {
            final chat = await _client.query({
              '@type': 'getChat',
              'chat_id': _personalChatId,
            });
            _personalChannelTitle = chat.str('title') ?? '';
          } catch (_) {
            _personalChannelTitle = '';
          }
        } else {
          _personalChannelTitle = '';
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  String _errorMessage(Object error) {
    if (error is TdError && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    return AppStrings.t(AppStringKeys.editProfileSaveFailed);
  }

  String get _displayName => '$_firstName $_lastName'.trim();

  Future<String?> _edit(
    String title,
    String initial, {
    String prefix = '',
    String hint = '',
    bool multiline = false,
    int? maxLength,
    TextInputType? keyboardType,
  }) {
    return NavoRouter.pushPage<String>(
      context,
      EditFieldView(
        title: title,
        initial: initial,
        prefix: prefix,
        hint: hint,
        multiline: multiline,
        maxLength: maxLength,
        keyboardType: keyboardType,
      ),
    );
  }

  Future<void> _editName() async {
    final result = await _edit(
      AppStrings.t(AppStringKeys.editProfileChangeName),
      _displayName,
      hint: AppStrings.t(AppStringKeys.loginFirstName),
    );
    if (result == null || result.isEmpty) return;
    final parts = result.split(RegExp(r'\s+'));
    final first = parts.first;
    final last = parts.skip(1).join(' ');
    try {
      await _client.query({
        '@type': 'setName',
        'first_name': first,
        'last_name': last,
      });
      setState(() {
        _firstName = first;
        _lastName = last;
      });
    } catch (_) {
      _toast(AppStrings.t(AppStringKeys.editProfileSaveFailed));
    }
  }

  Future<void> _editUsername() async {
    final value = await _edit(
      AppStrings.t(AppStringKeys.editProfileChangeUsername),
      _names.editable,
      prefix: '@',
      hint: AppStrings.t(AppStringKeys.editProfileSetUsername),
      keyboardType: TextInputType.visiblePassword,
    );
    if (value == null) return;
    try {
      await _client.query({'@type': 'setUsername', 'username': value});
      if (!mounted) return;
      setState(() => _names = _names.afterEdit(value));
    } catch (_) {
      _toast(AppStrings.t(AppStringKeys.editProfileUsernameUnavailable));
    }
  }

  Future<void> _editBio() async {
    var maxLength = 70;
    try {
      final option = await _client.query({
        '@type': 'getOption',
        'name': 'bio_length_max',
      });
      maxLength = (option.int64('value') ?? maxLength).clamp(1, 4096);
    } catch (_) {}
    if (!mounted) return;
    final value = await _edit(
      AppStrings.t(AppStringKeys.editProfileChangeBio),
      _bio,
      hint: AppStrings.t(AppStringKeys.editProfileBioPlaceholder),
      multiline: true,
      maxLength: maxLength,
    );
    if (value == null) return;
    try {
      await _client.query({'@type': 'setBio', 'bio': value});
      setState(() => _bio = value);
    } catch (_) {
      _toast(AppStrings.t(AppStringKeys.editProfileSaveFailed));
    }
  }

  String get _birthdayText {
    if (_bDay == null || _bMonth == null) {
      return AppStrings.t(AppStringKeys.editProfileTapToSet);
    }
    final base = AppStrings.t(AppStringKeys.profileDetailMonthDayDate, {
      'value1': _bMonth,
      'value2': _bDay,
    });
    return _bYear != null
        ? AppStrings.t(AppStringKeys.profileDetailYearMonthDate, {
            'value1': _bYear,
            'value2': base,
          })
        : base;
  }

  Future<void> _editBirthday() async {
    final result = await showGlassSheet<_BdayResult>(
      context: context,
      isScrollable: false,
      builder: (_) => SizedBox(
        height: 332,
        child: _BirthdayPickerSheet(
          day: _bDay,
          month: _bMonth,
          year: _bYear,
          canClear: _bDay != null,
        ),
      ),
    );
    if (result == null) return; // cancelled
    try {
      if (result.clear) {
        // birthdate: null removes it (TDLib setBirthdate).
        await _client.query({'@type': 'setBirthdate', 'birthdate': null});
        setState(() {
          _bDay = null;
          _bMonth = null;
          _bYear = null;
        });
      } else {
        // year 0 = "no year" (month/day only).
        await _client.query({
          '@type': 'setBirthdate',
          'birthdate': {
            '@type': 'birthdate',
            'day': result.day,
            'month': result.month,
            'year': result.year,
          },
        });
        setState(() {
          _bDay = result.day;
          _bMonth = result.month;
          _bYear = result.year == 0 ? null : result.year;
        });
      }
    } catch (_) {
      _toast(AppStrings.t(AppStringKeys.editProfileSaveFailed));
    }
  }

  Future<void> _editNameColor() async {
    await _openPeerColor(PeerColorTab.name);
  }

  Future<void> _editProfileColor() async {
    await _openPeerColor(PeerColorTab.profile);
  }

  Future<void> _openLocalPeerStyle() async {
    await NavoRouter.pushPage<bool>(
      context,
      LocalPeerStyleSettingsView(
        displayName: '$_firstName $_lastName'.trim().isEmpty
            ? _names.primary
            : '$_firstName $_lastName'.trim(),
        photo: _photo,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openPeerColor(PeerColorTab tab) async {
    final result = await NavoRouter.pushPage<PeerColorSettingsResult>(
      context,
      PeerColorSettingsView(
        initialTab: tab,
        initialNameColorId: _accentColorId,
        initialProfileColorId: _profileAccentColorId,
        displayName: '$_firstName $_lastName'.trim().isEmpty
            ? _names.primary
            : '$_firstName $_lastName'.trim(),
        photo: _photo,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _accentColorId = result.nameColorId;
      _profileAccentColorId = result.profileColorId;
    });
  }

  Future<void> _editPersonalChannel() async {
    final id = await NavoRouter.pushPage<int>(
      context,
      PersonalChannelPickerView(selectedChatId: _personalChatId),
    );
    if (id == null || id == _personalChatId) return;
    try {
      await _client.query({'@type': 'setPersonalChat', 'chat_id': id});
      var title = '';
      if (id != 0) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          title = chat.str('title') ?? '';
        } catch (_) {}
      }
      setState(() {
        _personalChatId = id;
        _personalChannelTitle = title;
      });
    } catch (e) {
      _toast(_errorMessage(e));
    }
  }

  void _editPhone() {
    _toast(AppStrings.t(AppStringKeys.editProfileChangePhoneOfficialOnly));
  }

  Future<void> _changeAvatar() async {
    final kind = await _chooseAvatarKind();
    if (kind == null) return;
    switch (kind) {
      case _AvatarKind.static:
        await _changeStaticAvatar();
      case _AvatarKind.animated:
        await _changeAnimatedAvatar();
    }
  }

  Future<_AvatarKind?> _chooseAvatarKind() {
    final c = context.colors;
    return showGlassSheet<_AvatarKind>(
      context: context,
      builder: (context) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      AppStrings.t(AppStringKeys.editProfileChooseAvatarType),
                      style: AppTextStyle.title(
                        c.textPrimary,
                      ).copyWith(fontSize: AppTextSize.title),
                    ),
                  ),
                ),
                _avatarKindTile(
                  context,
                  icon: HeroAppIcons.image,
                  title: AppStringKeys.editProfileStaticAvatar,
                  subtitle: AppStringKeys.editProfileStaticAvatarDescription,
                  onTap: () => Navigator.of(context).pop(_AvatarKind.static),
                ),
                _avatarKindTile(
                  context,
                  icon: HeroAppIcons.video,
                  title: AppStringKeys.editProfileAnimatedAvatar,
                  subtitle: AppStringKeys.editProfileAnimatedAvatarDescription,
                  onTap: () => Navigator.of(context).pop(_AvatarKind.animated),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _avatarKindTile(
    BuildContext context, {
    required AppIconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return NavigationRow(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: context.colors.action.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Center(
          child: AppIcon(icon, size: 21, color: context.colors.action),
        ),
      ),
      title: Text(
        AppStrings.t(title),
        style: AppTextStyle.body(
          c.textPrimary,
        ).copyWith(fontWeight: AppTextWeight.semibold),
      ),
      subtitle: Text(
        AppStrings.t(subtitle),
        style: AppTextStyle.caption(c.textSecondary),
      ),
    );
  }

  Future<void> _changeStaticAvatar() async {
    try {
      final img = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
      );
      if (img == null) return;
      if (!mounted) return;
      final edited = await openAvatarImageEditor(context, img.path);
      if (edited == null) return;
      final file = File(edited);
      if (!await file.exists() || await file.length() == 0) {
        _toast(AppStrings.t(AppStringKeys.editProfileInvalidAvatarFile));
        return;
      }
      await _client.query({
        '@type': 'setProfilePhoto',
        'photo': {
          '@type': 'inputChatPhotoStatic',
          'photo': {'@type': 'inputFileLocal', 'path': edited},
        },
        'is_public': false,
      });
      await _finishAvatarUpdate();
    } catch (e) {
      _toast(
        AppStrings.t(AppStringKeys.editProfileAvatarUpdateFailed, {
          'value1': e,
        }),
      );
    }
  }

  Future<void> _changeAnimatedAvatar() async {
    try {
      final video = await ImagePicker().pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 10),
      );
      if (video == null) return;
      final file = File(video.path);
      if (!await file.exists() || await file.length() == 0) {
        _toast(AppStrings.t(AppStringKeys.editProfileInvalidAvatarFile));
        return;
      }
      await _client.query({
        '@type': 'setProfilePhoto',
        'photo': {
          '@type': 'inputChatPhotoAnimation',
          'animation': {'@type': 'inputFileLocal', 'path': video.path},
          'main_frame_timestamp': 0.0,
        },
        'is_public': false,
      });
      await _finishAvatarUpdate();
    } catch (e) {
      _toast(
        AppStrings.t(AppStringKeys.editProfileAvatarUpdateFailed, {
          'value1': e,
        }),
      );
    }
  }

  Future<void> _finishAvatarUpdate() async {
    if (!mounted) return;
    _toast(AppStrings.t(AppStringKeys.editProfileAvatarUpdated));
    // The new photo propagates via updateUser after upload; re-read shortly.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final me = await _client.query({'@type': 'getMe'});
    if (mounted) {
      setState(() => _photo = TDParse.smallPhoto(me.obj('profile_photo')));
    }
  }

  void _toast(String m) => showToast(context, m);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.editProfileTitle),
              automaticallyImplyBack: widget.showBackButton,
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xxl,
                          18,
                          AppSpacing.xxl,
                          24,
                        ),
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _changeAvatar,
                            child: Column(
                              children: [
                                Center(
                                  child: PhotoAvatar(
                                    title: _displayName,
                                    photo: _photo,
                                    size: 88,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Center(
                                  child: Text(
                                    AppStrings.t(
                                      AppStringKeys.editProfileChangeAvatar,
                                    ),
                                    style: AppTextStyle.callout(
                                      context.colors.action,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          _field(
                            AppStrings.t(AppStringKeys.loginFirstName),
                            _displayName.isEmpty
                                ? AppStrings.t(
                                    AppStringKeys.editProfileTapToSet,
                                  )
                                : _displayName,
                            _editName,
                          ),
                          _field(
                            AppStrings.t(AppStringKeys.editProfileUsername),
                            _names.active.isEmpty
                                ? AppStrings.t(
                                    AppStringKeys
                                        .editProfileUsernameUnsetHandle,
                                  )
                                : _names.label,
                            _editUsername,
                            multiline: true,
                          ),
                          _field(
                            AppStrings.t(AppStringKeys.editProfilePhone),
                            _phone.isEmpty
                                ? AppStrings.t(
                                    AppStringKeys.editProfileNotBound,
                                  )
                                : TDParse.formatPhone(_phone),
                            _editPhone,
                          ),
                          _field(
                            AppStrings.t(
                              AppStringKeys.editProfilePersonalChannel,
                            ),
                            _personalChatId == 0 ||
                                    _personalChannelTitle.isEmpty
                                ? AppStrings.t(
                                    AppStringKeys
                                        .editProfilePersonalChannelUnset,
                                  )
                                : _personalChannelTitle,
                            _editPersonalChannel,
                            faded:
                                _personalChatId == 0 ||
                                _personalChannelTitle.isEmpty,
                          ),
                          _field(
                            AppStrings.t(AppStringKeys.profileDetailBirthday),
                            _birthdayText,
                            _editBirthday,
                            faded: _bDay == null,
                          ),
                          _field(
                            AppStrings.t(AppStringKeys.editProfileBio),
                            _bio.isEmpty
                                ? AppStrings.t(
                                    AppStringKeys.editProfileTapToFillBio,
                                  )
                                : _bio,
                            _editBio,
                            faded: _bio.isEmpty,
                          ),
                          _colorField(
                            AppStrings.t(AppStringKeys.editProfileNameColor),
                            _accentColorId,
                            _editNameColor,
                          ),
                          _colorField(
                            AppStrings.t(AppStringKeys.editProfileProfileColor),
                            _profileAccentColorId,
                            _editProfileColor,
                          ),
                          _localStyleEntry(),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _localStyleEntry() {
    final c = context.colors;
    return glassCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: NavigationRow(
        onTap: _openLocalPeerStyle,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        title: Text(
          AppStrings.t(AppStringKeys.localPeerStyleEntry),
          style: AppTextStyle.bodyLarge(c.textPrimary),
        ),
        subtitle: Text(
          AppStrings.t(AppStringKeys.localPeerStyleEntryHint),
          style: AppTextStyle.footnote(c.textSecondary),
        ),
      ),
    );
  }

  Widget _field(
    String label,
    String value,
    VoidCallback onTap, {
    bool faded = false,
    bool multiline = false,
  }) {
    final c = context.colors;
    return glassCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: NavigationRow(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        gap: 8,
        leading: SizedBox(
          width: 64,
          child: Text(label, style: AppTextStyle.body(c.textSecondary)),
        ),
        title: Text(
          value,
          maxLines: multiline ? null : 2,
          overflow: multiline ? TextOverflow.clip : TextOverflow.ellipsis,
          style: AppTextStyle.bodyLarge(faded ? c.textTertiary : c.textPrimary),
        ),
      ),
    );
  }

  /// A row whose value is a color swatch (name / profile accent color).
  Widget _colorField(String label, int colorId, VoidCallback onTap) {
    final c = context.colors;
    final color = (colorId >= 0 && colorId < kAccentColors.length)
        ? kAccentColors[colorId]
        : null;
    return glassCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: NavigationRow(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        gap: 8,
        leading: SizedBox(
          width: 64,
          child: Text(label, style: AppTextStyle.body(c.textSecondary)),
        ),
        title: color == null
            ? Text(
                AppStrings.t(AppStringKeys.editProfileDefault),
                style: AppTextStyle.bodyLarge(c.textTertiary),
              )
            : const SizedBox.shrink(),
        trailing: color == null
            ? null
            : Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
      ),
    );
  }
}

/// Result of [_BirthdayPickerSheet]: either a value (year 0 = no year) or clear.
class _BdayResult {
  const _BdayResult.set(this.day, this.month, this.year) : clear = false;
  const _BdayResult.clear() : day = 0, month = 0, year = 0, clear = true;
  final int day, month, year;
  final bool clear;
}

/// A Cupertino month/day(/optional year) wheel picker for the birthday, with a
/// "无年份" (no-year) option and a 清除生日 (clear) action. No Material.
class _BirthdayPickerSheet extends StatefulWidget {
  const _BirthdayPickerSheet({
    this.day,
    this.month,
    this.year,
    required this.canClear,
  });
  final int? day, month, year;
  final bool canClear;

  @override
  State<_BirthdayPickerSheet> createState() => _BirthdayPickerSheetState();
}

class _BirthdayPickerSheetState extends State<_BirthdayPickerSheet> {
  // Max day per month (Feb allows 29 so leap birthdays work without a year).
  static const _maxDays = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

  late int _month = widget.month ?? 1; // 1..12
  late int _day = widget.day ?? 1; // 1..31
  late final List<int> _years; // [thisYear .. 1900]
  late int _yearIdx; // 0 = 无年份, else _years[idx-1]
  late final FixedExtentScrollController _mc, _dc, _yc;

  @override
  void initState() {
    super.initState();
    final thisYear = DateTime.now().year;
    _years = [for (var y = thisYear; y >= 1900; y--) y];
    final hasYear = widget.year != null && widget.year != 0;
    _yearIdx = hasYear ? _years.indexOf(widget.year!) + 1 : 0;
    if (_yearIdx < 0) _yearIdx = 0;
    _mc = FixedExtentScrollController(initialItem: _month - 1);
    _dc = FixedExtentScrollController(initialItem: _day - 1);
    _yc = FixedExtentScrollController(initialItem: _yearIdx);
  }

  @override
  void dispose() {
    _mc.dispose();
    _dc.dispose();
    _yc.dispose();
    super.dispose();
  }

  void _done() {
    final year = _yearIdx == 0 ? 0 : _years[_yearIdx - 1];
    final day = _day.clamp(1, _maxDays[_month - 1]);
    Navigator.of(context).pop(_BdayResult.set(day, _month, year));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final labelStyle = AppTextStyle.bodyLarge(
      c.textPrimary,
    ).copyWith(fontSize: 18);
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              CupertinoButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  AppStrings.t(AppStringKeys.countryPickerCancel),
                  style: AppTextStyle.body(c.textSecondary),
                ),
              ),
              Text(
                AppStrings.t(AppStringKeys.profileDetailBirthday),
                style: AppTextStyle.bodyLarge(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              CupertinoButton(
                onPressed: _done,
                child: Text(
                  AppStrings.t(AppStringKeys.addMembersDone),
                  style: AppTextStyle.body(
                    context.colors.action,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ),
            ],
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: CupertinoPicker(
                    scrollController: _mc,
                    itemExtent: 36,
                    onSelectedItemChanged: (i) =>
                        setState(() => _month = i + 1),
                    children: [
                      for (var m = 1; m <= 12; m++)
                        Center(
                          child: Text(
                            AppStrings.t(AppStringKeys.editProfileBirthMonth, {
                              'value1': m,
                            }),
                            style: labelStyle,
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: CupertinoPicker(
                    scrollController: _dc,
                    itemExtent: 36,
                    onSelectedItemChanged: (i) => _day = i + 1,
                    children: [
                      for (var d = 1; d <= 31; d++)
                        Center(
                          child: Text(
                            AppStrings.t(AppStringKeys.editProfileBirthDay, {
                              'value1': d,
                            }),
                            style: labelStyle,
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: CupertinoPicker(
                    scrollController: _yc,
                    itemExtent: 36,
                    onSelectedItemChanged: (i) => _yearIdx = i,
                    children: [
                      Center(
                        child: Text(
                          AppStrings.t(AppStringKeys.editProfileNoBirthYear),
                          style: labelStyle,
                        ),
                      ),
                      for (final y in _years)
                        Center(
                          child: Text(
                            AppStrings.t(AppStringKeys.editProfileBirthYear, {
                              'value1': y,
                            }),
                            style: labelStyle,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (widget.canClear)
            CupertinoButton(
              onPressed: () =>
                  Navigator.of(context).pop(const _BdayResult.clear()),
              child: Text(
                AppStrings.t(AppStringKeys.editProfileClearBirthday),
                style: AppTextStyle.body(context.colors.danger),
              ),
            ),
        ],
      ),
    );
  }
}
