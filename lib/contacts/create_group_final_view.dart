//
//  create_group_final_view.dart
//
//  发起群聊 Step 2: set group name + optional avatar, then create a
//  supergroup and add the selected members.
//

import '../components/display_image.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/navo_router.dart';
import '../chat/image_edit_view.dart';
import '../components/app_icons.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';

class CreateGroupFinalView extends StatefulWidget {
  const CreateGroupFinalView({super.key, required this.members});
  final List<Contact> members;

  @override
  State<CreateGroupFinalView> createState() => _CreateGroupFinalViewState();
}

class _CreateGroupFinalViewState extends State<CreateGroupFinalView> {
  final TdClient _client = TdClient.shared;
  final _titleController = TextEditingController();
  String? _avatarPath;
  bool _creating = false;

  @override
  void dispose() {
    _titleController.dispose();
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

  Future<void> _create() async {
    if (_creating) return;
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      showToast(context, AppStrings.t(AppStringKeys.createGroupNameRequired));
      return;
    }
    setState(() => _creating = true);
    try {
      final chat = await _client.query({
        '@type': 'createNewSupergroupChat',
        'title': title,
        'is_channel': false,
        'description': '',
      });
      final chatId = chat.int64('id') ?? chat.int64('chat_id');
      if (chatId == null) throw StateError('missing chat id');

      final avatar = _avatarPath;
      if (avatar != null) {
        try {
          await _client.query({
            '@type': 'setChatPhoto',
            'chat_id': chatId,
            'photo': {
              '@type': 'inputChatPhotoStatic',
              'photo': {'@type': 'inputFileLocal', 'path': avatar},
            },
          });
        } catch (_) {
          if (mounted) {
            showToast(
              context,
              AppStrings.t(AppStringKeys.createGroupPhotoFailed),
            );
          }
        }
      }

      try {
        await _client.query({
          '@type': 'addChatMembers',
          'chat_id': chatId,
          'user_ids': widget.members.map((m) => m.id).toList(),
        });
      } catch (_) {
        if (mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.createGroupAddMembersPartial),
          );
        }
      }

      if (!mounted) return;
      NavoRouter.openChatById(
        context,
        chatId: chatId,
        title: title,
        replace: true,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _creating = false);
        showToast(context, AppStrings.t(AppStringKeys.createGroupFailed));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.only(top: 16, bottom: 24),
                  children: [
                    _nameSection(),
                    const SizedBox(height: 16),
                    _membersSection(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    final canCreate = !_creating && _titleController.text.trim().isNotEmpty;
    return NavHeader(
      title: AppStringKeys.createGroupSetNameTitle,
      onBack: _creating ? null : () => Navigator.of(context).pop(),
      automaticallyImplyBack: false,
      trailing: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canCreate ? _create : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Text(
            AppStrings.t(AppStringKeys.createWizardCreate),
            style: AppTextStyle.body(
              canCreate ? context.colors.action : c.textTertiary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ),
      ),
    );
  }

  Widget _nameSection() {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          GestureDetector(
            onTap: _creating ? null : _pickAvatar,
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
                      color: context.colors.action,
                    ),
                  ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: _titleController,
              enabled: !_creating,
              onChanged: (_) => setState(() {}),
              style: AppTextStyle.title(c.textPrimary),
              decoration: InputDecoration(
                hintText: AppStrings.t(AppStringKeys.groupManagementGroupName),
                hintStyle: TextStyle(color: c.textTertiary),
                border: InputBorder.none,
                isCollapsed: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _membersSection() {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Text(
            AppStrings.t(AppStringKeys.addMembersDoneWithCount, {
              'value1': widget.members.length,
            }),
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ),
        for (final m in widget.members)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                PhotoAvatar(title: m.name, photo: m.photo, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodyLarge(c.textPrimary),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
