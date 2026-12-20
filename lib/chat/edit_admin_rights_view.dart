//
//  edit_admin_rights_view.dart
//
//  Promote / edit / demote a group or channel administrator via
//  setChatMemberStatus + chatMemberStatusAdministrator / Member.
//  Owner (creator) UI matches official: all rights shown on, only
//  custom title + anonymity are mutable.
//

import 'package:flutter/material.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'chat_ownership_transfer.dart';

/// Known TDLib `chatAdministratorRights` keys used by the editor.
abstract final class AdminRightsKeys {
  static const all = <String>[
    'can_manage_chat',
    'can_change_info',
    'can_post_messages',
    'can_edit_messages',
    'can_delete_messages',
    'can_invite_users',
    'can_restrict_members',
    'can_pin_messages',
    'can_manage_topics',
    'can_promote_members',
    'can_manage_video_chats',
    'can_post_stories',
    'can_edit_stories',
    'can_delete_stories',
    'can_manage_direct_messages',
    'can_manage_tags',
    'can_send_welcome_messages',
    'is_anonymous',
  ];

  /// Conservative defaults when promoting a new admin.
  static const defaultOnPromote = <String>{
    'can_manage_chat',
    'can_change_info',
    'can_delete_messages',
    'can_invite_users',
    'can_pin_messages',
    'can_manage_video_chats',
    'can_post_stories',
    'can_edit_stories',
    'can_delete_stories',
  };

  static Map<String, bool> fromJson(Map<String, dynamic>? rights) {
    if (rights == null) return {for (final k in all) k: false};
    return {for (final k in all) k: rights[k] == true};
  }

  static Map<String, dynamic> toTd(Map<String, bool> rights) {
    return {
      '@type': 'chatAdministratorRights',
      for (final k in all) k: rights[k] == true,
    };
  }
}

class _RightRow {
  const _RightRow(this.key, this.labelKey) : children = const [];
  const _RightRow.bundle(this.labelKey, this.children) : key = null;

  final String? key;
  final String labelKey;
  final List<_RightRow> children;
}

class EditAdminRightsView extends StatefulWidget {
  const EditAdminRightsView({
    super.key,
    required this.chatId,
    required this.userId,
    required this.userName,
    required this.isChannel,
    required this.isNewAdmin,
    required this.readOnly,
    required this.initialCustomTitle,
    required this.initialRights,
    required this.myRights,
    required this.amCreator,
    this.isOwnerTarget = false,
    this.isBasicGroup = false,
    this.isForum = false,
    this.photo,
    this.statusText = '',
    this.transferAccount,
    this.onOwnershipTransferred,
  });

  final int chatId;
  final int userId;
  final String userName;
  final TdFileRef? photo;
  final String statusText;
  final bool isChannel;
  final bool isBasicGroup;
  final bool isForum;
  final bool isNewAdmin;

  /// Editing the chat creator (self) — save as chatMemberStatusCreator.
  final bool isOwnerTarget;
  final bool readOnly;
  final String initialCustomTitle;
  final Map<String, bool> initialRights;
  final Map<String, bool> myRights;
  final bool amCreator;
  final (int slot, int clientId)? transferAccount;
  final VoidCallback? onOwnershipTransferred;

  @override
  State<EditAdminRightsView> createState() => _EditAdminRightsViewState();
}

class _EditAdminRightsViewState extends State<EditAdminRightsView> {
  late final TextEditingController _titleCtrl;
  late Map<String, bool> _rights;
  bool _saving = false;

  static const _messages = _RightRow.bundle(
    AppStringKeys.chatAdminRightManageMessages,
    [
      _RightRow('can_post_messages', AppStringKeys.chatAdminRightPostMessages),
      _RightRow('can_edit_messages', AppStringKeys.chatAdminRightEditPosts),
      _deleteMessages,
    ],
  );
  static const _stories =
      _RightRow.bundle(AppStringKeys.chatAdminRightManageStories, [
        _RightRow('can_post_stories', AppStringKeys.chatAdminRightPostStories),
        _RightRow('can_edit_stories', AppStringKeys.chatAdminRightEditStories),
        _RightRow(
          'can_delete_stories',
          AppStringKeys.chatAdminRightDeleteStories,
        ),
      ]);
  static const _deleteMessages = _RightRow(
    'can_delete_messages',
    AppStringKeys.chatAdminRightDeleteMessages,
  );
  static const _manageCalls = _RightRow(
    'can_manage_video_chats',
    AppStringKeys.chatAdminRightManageCalls,
  );
  static const _welcome = _RightRow(
    'can_send_welcome_messages',
    AppStringKeys.chatAdminRightManageWelcome,
  );
  static const _addAdmins = _RightRow(
    'can_promote_members',
    AppStringKeys.chatAdminRightAddAdmins,
  );
  static const _channelRows = [
    _RightRow('can_change_info', AppStringKeys.chatAdminRightEditChannelInfo),
    _messages,
    _stories,
    _RightRow(
      'can_manage_direct_messages',
      AppStringKeys.chatAdminRightManageDirectMessages,
    ),
    _RightRow('can_invite_users', AppStringKeys.chatAdminRightAddSubscribers),
    _manageCalls,
    _welcome,
    _addAdmins,
  ];

  late final Set<String> _expanded;

  List<_RightRow> get _rows => widget.isChannel
      ? _channelRows
      : [
          const _RightRow(
            'can_change_info',
            AppStringKeys.chatAdminRightEditGroupInfo,
          ),
          _deleteMessages,
          const _RightRow(
            'can_restrict_members',
            AppStringKeys.chatAdminRightBanUsers,
          ),
          const _RightRow(
            'can_invite_users',
            AppStringKeys.chatAdminRightAddMembers,
          ),
          const _RightRow(
            'can_pin_messages',
            AppStringKeys.groupManagementPermissionPinMessages,
          ),
          if (widget.isForum)
            const _RightRow(
              'can_manage_topics',
              AppStringKeys.chatAdminRightManageTopics,
            ),
          if (!widget.isBasicGroup) _stories,
          _manageCalls,
          _welcome,
          if (!widget.isBasicGroup)
            const _RightRow(
              'is_anonymous',
              AppStringKeys.chatAdminRightAnonymous,
            ),
          if (!widget.isBasicGroup) _addAdmins,
        ];

  @override
  void initState() {
    super.initState();
    _expanded = widget.isChannel ? {_messages.labelKey, _stories.labelKey} : {};
    _titleCtrl = TextEditingController(text: widget.initialCustomTitle);
    _rights = {
      for (final k in AdminRightsKeys.all) k: widget.initialRights[k] == true,
    };
    if (widget.isOwnerTarget) {
      // Owner always has full rights; only anonymity reflects real state.
      for (final k in AdminRightsKeys.all) {
        if (k != 'is_anonymous') _rights[k] = true;
      }
    } else if (widget.isNewAdmin && !widget.amCreator) {
      for (final k in AdminRightsKeys.all) {
        if (widget.myRights[k] != true) _rights[k] = false;
      }
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  bool _canToggle(String key) {
    if (widget.readOnly || _saving) return false;
    // Owner: only anonymity is mutable (official Telegram).
    if (widget.isOwnerTarget) return key == 'is_anonymous' && !widget.isChannel;
    return widget.amCreator || widget.myRights[key] == true;
  }

  Future<void> _save() async {
    if (widget.readOnly || _saving) return;
    setState(() => _saving = true);
    try {
      if (widget.isOwnerTarget) {
        await TdClient.shared.query({
          '@type': 'setChatMemberStatus',
          'chat_id': widget.chatId,
          'member_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
          'status': {
            '@type': 'chatMemberStatusCreator',
            'is_anonymous':
                !widget.isChannel && _rights['is_anonymous'] == true,
            'is_member': true,
          },
        });
      } else {
        final rights = Map<String, bool>.of(_rights);
        if (!widget.amCreator) {
          for (final k in AdminRightsKeys.all) {
            if (widget.myRights[k] != true) {
              rights[k] = !widget.isNewAdmin && widget.initialRights[k] == true;
            }
          }
        }
        if (rights.entries.any((e) => e.key != 'is_anonymous' && e.value)) {
          rights['can_manage_chat'] = true;
        }
        await TdClient.shared.query({
          '@type': 'setChatMemberStatus',
          'chat_id': widget.chatId,
          'member_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
          'status': {
            '@type': 'chatMemberStatusAdministrator',
            'can_be_edited': true,
            'rights': AdminRightsKeys.toTd(rights),
          },
        });
      }
      final title = _titleCtrl.text.trim();
      if (!widget.isChannel && title != widget.initialCustomTitle.trim()) {
        await TdClient.shared.query({
          '@type': 'setChatMemberTag',
          'chat_id': widget.chatId,
          'user_id': widget.userId,
          'tag': title,
        });
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, AppStrings.t(AppStringKeys.chatAdminsSaveFailed));
      }
    }
  }

  Future<void> _demote() async {
    if (widget.readOnly ||
        widget.isNewAdmin ||
        widget.isOwnerTarget ||
        _saving) {
      return;
    }
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.chatAdminsDismissTitle,
      message: AppStrings.t(AppStringKeys.chatAdminsDismissConfirm, {
        'value1': widget.userName,
      }),
      confirmText: AppStringKeys.chatAdminsDismiss,
      destructive: true,
    );
    if (!ok) return;
    setState(() => _saving = true);
    try {
      await TdClient.shared.query({
        '@type': 'setChatMemberStatus',
        'chat_id': widget.chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
        'status': {'@type': 'chatMemberStatusMember'},
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, AppStrings.t(AppStringKeys.chatAdminsSaveFailed));
      }
    }
  }

  Future<void> _transferOwnership() async {
    final account = widget.transferAccount;
    if (account == null || _saving) return;
    setState(() => _saving = true);
    final transferred = await confirmChatOwnershipTransfer(
      context,
      client: TdClient.shared,
      slot: account.$1,
      clientId: account.$2,
      chatId: widget.chatId,
      userId: widget.userId,
      userName: widget.userName,
      isChannel: widget.isChannel,
    );
    if (!mounted) return;
    if (transferred) {
      final sameAccount = TdClient.shared.isClientActiveForSlot(
        account.$1,
        account.$2,
      );
      if (sameAccount) {
        widget.onOwnershipTransferred?.call();
        showToast(context, AppStringKeys.chatTransferSuccess);
      }
      Navigator.of(context).pop(sameAccount);
    } else {
      setState(() => _saving = false);
    }
  }

  String get _tagHint {
    if (widget.isOwnerTarget) {
      return AppStrings.t(AppStringKeys.chatAdminsCustomTitleHintOwner);
    }
    return AppStrings.t(AppStringKeys.chatAdminsCustomTitleHint);
  }

  String get _tagPlaceholder {
    if (widget.isOwnerTarget) {
      return AppStrings.t(AppStringKeys.chatAdminsOwnerDefaultTag);
    }
    return AppStrings.t(AppStringKeys.groupManagementLogAdmin);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Official uses the same "管理员" title for owner self-edit.
    final title = widget.isNewAdmin
        ? AppStrings.t(AppStringKeys.chatAdminsAdd)
        : AppStrings.t(AppStringKeys.chatAdminsTitle);
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: title, onBack: () => Navigator.of(context).pop()),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: glassCard(
                      enableBlur: false,
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: ListTile(
                        leading: PhotoAvatar(
                          title: widget.userName,
                          photo: widget.photo,
                          size: 48,
                        ),
                        title: Text(
                          widget.userName,
                          style: AppTextStyle.title(
                            c.textPrimary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                        subtitle: widget.statusText.isEmpty
                            ? null
                            : Text(
                                widget.statusText,
                                style: AppTextStyle.footnote(c.textSecondary),
                              ),
                      ),
                    ),
                  ),
                  if (!widget.isChannel) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(
                        AppStrings.t(AppStringKeys.chatAdminsCustomTitle),
                        style: AppTextStyle.footnote(c.textSecondary),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _titleCtrl,
                        enabled: !widget.readOnly && !_saving,
                        maxLength: 16,
                        decoration: InputDecoration(
                          hintText: _tagPlaceholder,
                          filled: true,
                          fillColor: surfaceFill(context),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                            borderSide: BorderSide.none,
                          ),
                          isDense: true,
                          counterText: '',
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                      child: Text(
                        _tagHint,
                        style: AppTextStyle.footnote(c.textTertiary),
                      ),
                    ),
                  ],
                  NavoGlassSection(
                    title: AppStrings.t(AppStringKeys.chatAdminsRightsSection),
                    children: [
                      for (final row in _rows) ..._buildRightRow(row, c),
                    ],
                  ),
                  if (_rights['can_promote_members'] == true &&
                      !widget.isOwnerTarget &&
                      _rows.contains(_addAdmins))
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        AppStrings.t(AppStringKeys.chatAdminRightAddAdminsHint),
                        style: AppTextStyle.footnote(c.textSecondary),
                      ),
                    ),
                  if (widget.transferAccount != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                      child: NavoGlassButton(
                        onPressed: _saving ? null : _transferOwnership,
                        label: AppStrings.t(
                          widget.isChannel
                              ? AppStringKeys.chatTransferChannel
                              : AppStringKeys.chatTransferGroup,
                        ),
                      ),
                    ),
                  if (!widget.readOnly &&
                      !widget.isNewAdmin &&
                      !widget.isOwnerTarget) ...[
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: NavoGlassButton(
                        onPressed: _saving ? null : _demote,
                        foregroundColor: Colors.red,
                        child: Text(
                          AppStrings.t(AppStringKeys.chatAdminsDismiss),
                        ),
                      ),
                    ),
                  ],
                  if (!widget.readOnly) ...[
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: NavoGlassButton(
                        prominent: true,
                        onPressed: _saving ? null : _save,
                        child: _saving
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                AppStrings.t(AppStringKeys.chatAdminRightsDone),
                                style: const TextStyle(
                                  fontSize: AppTextSize.bodyLarge,
                                  fontWeight: AppTextWeight.semibold,
                                ),
                              ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildRightRow(_RightRow row, AppColors colors) {
    if (row.key case final key?) {
      return [
        NavoGlassSwitchTile(
          title: Text(
            AppStrings.t(row.labelKey),
            style: AppTextStyle.body(colors.textPrimary),
          ),
          value: _rights[key] == true,
          onChanged: _canToggle(key)
              ? (value) => setState(() => _rights[key] = value)
              : null,
        ),
      ];
    }
    final enabled = row.children
        .where((child) => _canToggle(child.key!))
        .toList();
    final selected = row.children
        .where((child) => _rights[child.key] == true)
        .length;
    final allSelected = selected == row.children.length;
    final expanded = _expanded.contains(row.labelKey);
    return [
      ListTile(
        title: Text(
          '${AppStrings.t(row.labelKey)} $selected/${row.children.length}',
        ),
        onTap: () => setState(() {
          if (expanded) {
            _expanded.remove(row.labelKey);
          } else {
            _expanded.add(row.labelKey);
          }
        }),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(expanded ? NavoGlyph.chevronUp : NavoGlyph.chevronDown),
            NavoGlassSwitch(
              value: allSelected,
              onChanged: enabled.isEmpty
                  ? null
                  : (_) {
                      final turnOn = enabled.any(
                        (child) => _rights[child.key] != true,
                      );
                      setState(() {
                        for (final child in enabled) {
                          _rights[child.key!] = turnOn;
                        }
                      });
                    },
            ),
          ],
        ),
      ),
      if (expanded)
        for (final child in row.children)
          CheckboxListTile(
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(AppStrings.t(child.labelKey)),
            value: _rights[child.key] == true,
            onChanged: _canToggle(child.key!)
                ? (value) => setState(() => _rights[child.key!] = value == true)
                : null,
          ),
    ];
  }
}
