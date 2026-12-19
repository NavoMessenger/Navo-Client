//
//  create_channel_view.dart
//
//  Official-style channel create wizard:
//  Step 0: name / description / avatar → createNewSupergroupChat
//  Step 1: public/private + username or invite link
//  Step 2: optional invite members
//

import '../components/display_image.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:share_plus/share_plus.dart';

import '../app/navo_router.dart';
import '../chat/chat_invite.dart';
import '../chat/image_edit_view.dart';
import '../components/app_icons.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'contact_picker_view.dart';

class CreateChannelView extends StatefulWidget {
  const CreateChannelView({super.key, this.showBackButton = true});

  /// Hide root back when opened in desktop split detail.
  final bool showBackButton;

  @override
  State<CreateChannelView> createState() => _CreateChannelViewState();
}

class _CreateChannelViewState extends State<CreateChannelView> {
  final TdClient _client = TdClient.shared;
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _usernameController = TextEditingController();

  int _step = 0;
  String? _avatarPath;
  bool _busy = false;

  int? _chatId;
  int? _supergroupId;
  String _title = '';

  bool _isPublic = false;
  String? _inviteLink;
  String? _usernameStatus; // available / unavailable / checking / invalid
  Timer? _usernameDebounce;

  @override
  void dispose() {
    _usernameDebounce?.cancel();
    _titleController.dispose();
    _descController.dispose();
    _usernameController.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    try {
      final img = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
      );
      if (img == null || !mounted) return;
      final edited = await openAvatarImageEditor(context, img.path);
      if (edited == null || !mounted) return;
      final file = File(edited);
      if (!await file.exists() || await file.length() == 0) return;
      setState(() => _avatarPath = edited);
    } catch (_) {}
  }

  Future<void> _setPhotoIfNeeded(int chatId) async {
    final avatar = _avatarPath;
    if (avatar == null) return;
    try {
      await _client.query({
        '@type': 'setChatPhoto',
        'chat_id': chatId,
        'photo': {
          '@type': 'inputChatPhotoStatic',
          'photo': {'@type': 'inputFileLocal', 'path': avatar},
        },
      });
    } catch (_) {}
  }

  Future<void> _createChannel() async {
    final title = _titleController.text.trim();
    if (title.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final chat = await _client.query({
        '@type': 'createNewSupergroupChat',
        'title': title,
        'is_channel': true,
        'description': _descController.text.trim(),
      });
      final chatId = chat.int64('id') ?? chat.int64('chat_id');
      if (chatId == null) throw StateError('missing chat id');

      await _setPhotoIfNeeded(chatId);

      int? sgid;
      try {
        final fullChat = await _client.query({
          '@type': 'getChat',
          'chat_id': chatId,
        });
        sgid = fullChat.obj('type')?.int64('supergroup_id');
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _chatId = chatId;
        _supergroupId = sgid;
        _title = title;
        _step = 1;
        _busy = false;
        _isPublic = false;
      });
      unawaited(_loadInviteLink());
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatListCreateChannelFailed),
        );
      }
    }
  }

  Future<void> _loadInviteLink() async {
    final sgid = _supergroupId;
    final chatId = _chatId;
    if (sgid == null || chatId == null) return;
    try {
      final full = await _client.query({
        '@type': 'getSupergroupFullInfo',
        'supergroup_id': sgid,
      });
      var link = full.obj('invite_link')?.str('invite_link');
      if (link == null || link.isEmpty) {
        final created = await _client.query({
          '@type': 'createChatInviteLink',
          'chat_id': chatId,
          'name': '',
          'expiration_date': 0,
          'member_limit': 0,
          'creates_join_request': false,
        });
        link = created.str('invite_link');
      }
      if (!mounted) return;
      setState(() => _inviteLink = link);
    } catch (_) {}
  }

  void _onUsernameChanged(String raw) {
    _usernameDebounce?.cancel();
    final username = raw.trim().replaceAll('@', '');
    if (!_isPublic) return;
    if (username.length < 5) {
      setState(() => _usernameStatus = username.isEmpty ? null : 'invalid');
      return;
    }
    setState(() => _usernameStatus = 'checking');
    _usernameDebounce = Timer(const Duration(milliseconds: 450), () {
      unawaited(_checkUsername(username));
    });
  }

  Future<void> _checkUsername(String username) async {
    final chatId = _chatId;
    if (chatId == null) return;
    try {
      final res = await _client.query({
        '@type': 'checkChatUsername',
        'chat_id': chatId,
        'username': username,
      });
      if (!mounted) return;
      final type = res.type ?? '';
      setState(() {
        if (type == 'checkChatUsernameResultOk') {
          _usernameStatus = 'available';
        } else if (type == 'checkChatUsernameResultUsernameInvalid') {
          _usernameStatus = 'invalid';
        } else {
          _usernameStatus = 'unavailable';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _usernameStatus = 'unavailable');
    }
  }

  Future<void> _finishTypeStep() async {
    if (_busy || _chatId == null) return;
    if (_isPublic) {
      final username = _usernameController.text.trim().replaceAll('@', '');
      if (username.isEmpty ||
          _usernameStatus == 'invalid' ||
          _usernameStatus == 'checking' ||
          _usernameStatus != 'available') {
        final key = _usernameStatus == 'invalid'
            ? AppStringKeys.createChannelUsernameInvalid
            : AppStringKeys.createChannelUsernameUnavailable;
        showToast(context, AppStrings.t(key));
        return;
      }
      setState(() => _busy = true);
      try {
        final sgid = _supergroupId;
        if (sgid != null) {
          await _client.query({
            '@type': 'setSupergroupUsername',
            'supergroup_id': sgid,
            'username': username,
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() => _busy = false);
          showToast(
            context,
            AppStrings.t(AppStringKeys.createChannelUsernameUnavailable),
          );
          return;
        }
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _step = 2;
      });
    } else {
      setState(() => _step = 2);
    }
  }

  void _openChat() {
    final chatId = _chatId;
    if (chatId == null) return;
    NavoRouter.openChatById(
      context,
      chatId: chatId,
      title: _title,
      replace: true,
    );
  }

  Future<void> _inviteMembers(List<Contact> selected) async {
    final chatId = _chatId;
    if (chatId == null) return;
    try {
      await _client.query({
        '@type': 'addChatMembers',
        'chat_id': chatId,
        'user_ids': selected.map((c) => c.id).toList(),
      });
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.addMembersInvitePermissionError),
        );
      }
    }
    if (!mounted) return;
    _openChat();
  }

  @override
  Widget build(BuildContext context) {
    if (_step == 2 && _chatId != null) {
      return ContactPickerView(
        title: AppStrings.t(AppStringKeys.createChannelInviteSubscribers),
        allowSkip: true,
        onSkip: _openChat,
        doneLabelWhenEmpty: AppStrings.t(AppStringKeys.addMembersDone),
        onDone: _inviteMembers,
      );
    }

    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(),
            Expanded(child: _step == 0 ? _buildStep0() : _buildStep1()),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    final title = _step == 0
        ? AppStrings.t(AppStringKeys.chatListCreateChannel)
        : AppStrings.t(AppStringKeys.createChannelSettings);

    String doneLabel;
    VoidCallback? onDone;
    if (_step == 0) {
      doneLabel = AppStrings.t(AppStringKeys.createWizardCreate);
      onDone = (_titleController.text.trim().isEmpty || _busy)
          ? null
          : _createChannel;
    } else {
      doneLabel = AppStrings.t(AppStringKeys.createGroupNext);
      onDone = _busy ? null : _finishTypeStep;
    }

    final showBack = widget.showBackButton || _step == 1;
    return NavHeader(
      title: title,
      onBack: !showBack || _busy
          ? null
          : () {
              if (_step == 1) {
                // Channel already created — go to chat on back.
                _openChat();
              } else {
                Navigator.of(context).pop();
              }
            },
      automaticallyImplyBack: false,
      trailing: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onDone,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Text(
            doneLabel,
            style: AppTextStyle.body(
              onDone != null ? AppTheme.brand : c.textTertiary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStep0() {
    final c = context.colors;
    return ListView(
      padding: const EdgeInsets.only(top: 16, bottom: 24),
      children: [
        Container(
          color: c.background,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: _busy ? null : _pickAvatar,
                child: _avatarPath != null
                    ? ClipOval(
                        child: DisplayImage.file(
                          File(_avatarPath!),
                          width: 64,
                          height: 64,
                          fit: BoxFit.cover,
                        ),
                      )
                    : Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: c.groupedBackground,
                          shape: BoxShape.circle,
                        ),
                        child: AppIcon(
                          HeroAppIcons.camera,
                          size: 26,
                          color: AppTheme.brand,
                        ),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  children: [
                    TextField(
                      controller: _titleController,
                      enabled: !_busy,
                      onChanged: (_) => setState(() {}),
                      style: AppTextStyle.title(c.textPrimary),
                      decoration: InputDecoration(
                        hintText: AppStrings.t(
                          AppStringKeys.chatListChannelName,
                        ),
                        hintStyle: TextStyle(color: c.textTertiary),
                        border: InputBorder.none,
                        isCollapsed: true,
                      ),
                    ),
                    Divider(height: 20, color: c.divider),
                    TextField(
                      controller: _descController,
                      enabled: !_busy,
                      maxLines: 3,
                      minLines: 2,
                      style: AppTextStyle.body(c.textPrimary),
                      decoration: InputDecoration(
                        hintText: AppStrings.t(
                          AppStringKeys.createChannelDescriptionHint,
                        ),
                        hintStyle: TextStyle(color: c.textTertiary),
                        border: InputBorder.none,
                        isCollapsed: true,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Text(
            AppStrings.t(AppStringKeys.createChannelDescription),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _buildStep1() {
    final c = context.colors;
    return ListView(
      padding: const EdgeInsets.only(top: 16, bottom: 24),
      children: [
        Container(
          color: c.background,
          child: Column(
            children: [
              _typeRow(
                title: AppStrings.t(AppStringKeys.createChannelPublic),
                selected: _isPublic,
                onTap: () {
                  setState(() {
                    _isPublic = true;
                    _usernameStatus = null;
                  });
                  _onUsernameChanged(_usernameController.text);
                },
              ),
              Divider(height: 0.5, indent: 16, color: c.divider),
              _typeRow(
                title: AppStrings.t(AppStringKeys.createChannelPrivate),
                selected: !_isPublic,
                onTap: () {
                  setState(() {
                    _isPublic = false;
                    _usernameStatus = null;
                  });
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Text(
            _isPublic
                ? AppStrings.t(AppStringKeys.createChannelPublicHint)
                : AppStrings.t(AppStringKeys.createChannelPrivateHint),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ),
        if (_isPublic) _usernameSection() else _inviteLinkSection(),
      ],
    );
  }

  Widget _typeRow({
    required String title,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: AppTextStyle.bodyLarge(c.textPrimary)),
            ),
            Icon(
              selected
                  ? HeroAppIcons.circleCheck.data
                  : HeroAppIcons.circle.data,
              size: 22,
              color: selected ? AppTheme.brand : c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _usernameSection() {
    final c = context.colors;
    String? statusText;
    Color? statusColor;
    switch (_usernameStatus) {
      case 'checking':
        statusText = AppStrings.t(AppStringKeys.createChannelUsernameChecking);
        statusColor = c.textSecondary;
      case 'available':
        statusText = AppStrings.t(AppStringKeys.createChannelUsernameAvailable);
        statusColor = AppTheme.onlineDot;
      case 'unavailable':
        statusText = AppStrings.t(
          AppStringKeys.createChannelUsernameUnavailable,
        );
        statusColor = const Color(0xFFFF3B30);
      case 'invalid':
        statusText = AppStrings.t(AppStringKeys.createChannelUsernameInvalid);
        statusColor = const Color(0xFFFF3B30);
    }

    return Container(
      color: c.background,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(AppStringKeys.createChannelUsername),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                ChatInvite.publicPrefix,
                style: AppTextStyle.bodyLarge(c.textSecondary),
              ),
              Expanded(
                child: TextField(
                  controller: _usernameController,
                  enabled: !_busy,
                  onChanged: _onUsernameChanged,
                  style: AppTextStyle.bodyLarge(c.textPrimary),
                  decoration: InputDecoration(
                    hintText: AppStrings.t(
                      AppStringKeys.createChannelUsernameHint,
                    ),
                    hintStyle: TextStyle(color: c.textTertiary),
                    border: InputBorder.none,
                    isCollapsed: true,
                  ),
                ),
              ),
            ],
          ),
          if (statusText != null) ...[
            const SizedBox(height: 8),
            Text(
              statusText,
              style: AppTextStyle.footnote(statusColor ?? c.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _inviteLinkSection() {
    final c = context.colors;
    final link = _inviteLink;
    final hasLink = link != null && link.isNotEmpty;
    return Container(
      color: c.background,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(AppStringKeys.createChannelInviteLink),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
          const SizedBox(height: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: !hasLink
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (!mounted) return;
                    showToast(
                      context,
                      AppStrings.t(AppStringKeys.createChannelCopied),
                    );
                  },
            child: Text(
              hasLink ? link : '…',
              style: AppTextStyle.body(AppTheme.brand),
            ),
          ),
          if (hasLink) ...[
            const SizedBox(height: 12),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => SharePlus.instance.share(ShareParams(text: link)),
              child: Text(
                AppStrings.t(AppStringKeys.channelManagementInviteShare),
                style: AppTextStyle.body(
                  AppTheme.brand,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
