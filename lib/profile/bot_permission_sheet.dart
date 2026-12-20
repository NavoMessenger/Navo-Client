//
//  bot_permission_sheet.dart
//
//  对齐官方「添加到群组或频道」：选完聊天后设置 bot 权限。
//  群：「以管理员身份添加」开关（默认开），关闭则为普通成员；频道：固定管理员。
//  权限项为右侧开关，默认全部开启，与官方 macOS「Add Bot」一致。
//  确认后由 TDLib 执行添加，失败给出明确提示。
//

import 'package:flutter/material.dart';

import '../chat/edit_admin_rights_view.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'package:navo/components/navo_glass_components.dart';

/// 携带「失败原因对应的 l10n 键」的内部异常，用于区分加人/提权失败。
class _BotAddFailure implements Exception {
  const _BotAddFailure(this.key);
  final String key;
}

/// 权限设置弹窗（对齐官方）；添加成功返回 true。
Future<bool?> showBotPermissionSheet(
  BuildContext context, {
  required int botUserId,
  required String botTitle,
  required ChatSummary chat,
  Set<String>? requestedRights,
  int? clientId,
  bool Function()? isCurrent,
}) {
  final key = GlobalKey<BotPermissionSheetState>();
  return showGlassDialog<bool>(
    context: context,
    title: AppStringKeys.botPermTitle,
    content: BotPermissionSheet(
      key: key,
      botUserId: botUserId,
      botTitle: botTitle,
      chat: chat,
      requestedRights: requestedRights,
      clientId: clientId,
      isCurrent: isCurrent,
    ),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.botPermCancel),
        onTap: () => Navigator.of(ctx).pop(false),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.botPermConfirm),
        emphasized: true,
        onTap: () => key.currentState?.submit(),
      ),
    ],
  );
}

class BotPermissionSheet extends StatefulWidget {
  const BotPermissionSheet({
    super.key,
    required this.botUserId,
    required this.botTitle,
    required this.chat,
    this.requestedRights,
    this.clientId,
    this.isCurrent,
  });

  final int botUserId;
  final String botTitle;
  final ChatSummary chat;
  final Set<String>? requestedRights;
  final int? clientId;
  final bool Function()? isCurrent;

  @override
  State<BotPermissionSheet> createState() => BotPermissionSheetState();
}

class BotPermissionSheetState extends State<BotPermissionSheet> {
  bool _admin = true; // 群：成员/管理员；频道固定管理员
  bool _submitting = false;
  bool _loadingExistingRights = false;
  bool _canEditExistingAdmin = true;

  // 与 EditAdminRightsView 保持同一组可见权限和默认值。未展示的
  // TDLib 字段明确关闭，避免将 UI 未授权的能力一并授予 Bot。
  late final _perms = <String, bool>{
    for (final key in AdminRightsKeys.all) key: false,
    if (widget.requestedRights == null)
      for (final key in _visibleKeys) key: true
    else
      for (final key in widget.requestedRights!) key: true,
    'can_manage_chat': true,
  };

  bool get _isChannel => widget.chat.kind == ChatKind.channel;
  bool get _isCurrent => widget.isCurrent?.call() ?? true;

  Future<Map<String, dynamic>> _query(Map<String, dynamic> request) {
    if (!_isCurrent) {
      throw const _BotAddFailure(AppStringKeys.botPermFailed);
    }
    final clientId = widget.clientId;
    return clientId == null
        ? TdClient.shared.query(request)
        : TdClient.shared.queryTo(request, clientId);
  }

  /// 与群/频道“管理员”设置页一致的展示顺序。Stories 在该页面也合并
  /// 为一个开关，实际同步 TDLib 所需的三个权限位。
  static const _groupKeys = <String>[
    'can_change_info',
    'can_delete_messages',
    'can_restrict_members',
    'can_invite_users',
    'can_pin_messages',
    'can_post_stories',
    'can_edit_stories',
    'can_delete_stories',
    'can_manage_video_chats',
    'is_anonymous',
    'can_promote_members',
  ];
  static const _channelExtraKeys = <String>[
    'can_post_messages',
    'can_edit_messages',
    'can_manage_direct_messages',
  ];
  static const _storyKeys = <String>[
    'can_post_stories',
    'can_edit_stories',
    'can_delete_stories',
  ];

  List<String> get _visibleKeys => [
    ..._groupKeys.where((key) => _isChannel ? key != 'is_anonymous' : true),
    if (_isChannel) ..._channelExtraKeys,
  ];

  String _labelFor(String key) => switch (key) {
    'can_change_info' => AppStringKeys.groupManagementPermissionEditGroupInfo,
    'can_delete_messages' => AppStringKeys.chatAdminRightDeleteMessages,
    'can_restrict_members' => AppStringKeys.chatAdminRightBanUsers,
    'can_invite_users' => AppStringKeys.chatAdminRightInviteUsers,
    'can_pin_messages' => AppStringKeys.groupManagementPermissionPinMessages,
    'can_manage_video_chats' => AppStringKeys.chatAdminRightManageCalls,
    'is_anonymous' => AppStringKeys.chatAdminRightAnonymous,
    'can_promote_members' => AppStringKeys.chatAdminRightAddAdmins,
    'can_post_messages' => AppStringKeys.chatAdminRightPostMessages,
    'can_edit_messages' => AppStringKeys.chatAdminRightEditMessages,
    'can_manage_direct_messages' =>
      AppStringKeys.chatAdminRightManageDirectMessages,
    _ => throw ArgumentError.value(key, 'key', 'Unknown admin right'),
  };

  bool get _storiesOn => _storyKeys.every((key) => _perms[key] == true);

  @override
  void initState() {
    super.initState();
    _loadExistingRights();
  }

  /// 再次选择已添加的 Bot 时，弹窗必须显示服务器上的真实权限，而不是
  /// 新管理员的默认全选值。未在当前界面展示的权限也会保留，避免保存时
  /// 意外撤销它们。
  Future<void> _loadExistingRights() async {
    setState(() => _loadingExistingRights = true);
    try {
      final member = Map<String, dynamic>.of(
        await _query({
          '@type': 'getChatMember',
          'chat_id': widget.chat.id,
          'member_id': {
            '@type': 'messageSenderUser',
            'user_id': widget.botUserId,
          },
        }),
      );
      final status = member['status'];
      if (status is! Map<String, dynamic> ||
          status['@type'] != 'chatMemberStatusAdministrator') {
        return;
      }
      final currentRights = status['rights'];
      if (currentRights is! Map<String, dynamic>) return;
      if (!mounted || !_isCurrent) return;
      setState(() {
        for (final key in AdminRightsKeys.all) {
          _perms[key] =
              currentRights[key] == true ||
              (widget.requestedRights?.contains(key) ?? false);
        }
        _canEditExistingAdmin = status['can_be_edited'] == true;
      });
    } catch (error) {
      // 读取失败不阻断首次添加；提交时仍由 TDLib 返回实际权限错误。
      debugPrint('[Navo] load bot admin rights failed: $error');
    } finally {
      if (mounted) setState(() => _loadingExistingRights = false);
    }
  }

  /// 对齐 TDLib `InternalLinkTypeBotAddToChannel` 官方流程：
  /// 频道直接 `setChatMemberStatus`（设为管理员即加入），不需要也不应
  /// 先 `addChatMembers`（该方法不适用于向频道添加 Bot）。
  /// 群保持「先加成员、再提权」；两者都以 `rights` 嵌套结构提交权限，
  /// 与项目内管理员编辑页同一格式。
  Future<void> _add() async {
    if (_submitting || _loadingExistingRights) return;
    if (!_isCurrent) {
      showToast(context, AppStringKeys.botPermFailed);
      return;
    }
    setState(() => _submitting = true);
    final userId = widget.botUserId;
    try {
      final member = Map<String, dynamic>.of(
        await _query({
          '@type': 'getChatMember',
          'chat_id': widget.chat.id,
          'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
        }),
      );
      final status = member['status'];
      final statusType = status is Map<String, dynamic>
          ? status['@type'] as String?
          : null;
      final isAlreadyMember =
          statusType != null &&
          switch (statusType) {
            'chatMemberStatusAdministrator' ||
            'chatMemberStatusMember' ||
            'chatMemberStatusCreator' ||
            'chatMemberStatusRestricted' => true,
            _ => false,
          };
      if (_isChannel) {
        // 频道：设为管理员即加入，无需（也不能）先用 addChatMembers。
        await _setAdmin(userId);
      } else if (_admin) {
        if (!isAlreadyMember) {
          await _addBotMember(userId);
        }
        await _setAdmin(userId);
      } else {
        if (statusType == 'chatMemberStatusAdministrator') {
          await _setMember(userId);
        } else if (!isAlreadyMember) {
          await _addBotMember(userId);
        }
      }
      if (!mounted || !_isCurrent) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      debugPrint('[Navo] add bot to chat failed: $e');
      showToast(context, _failureKey(e));
      setState(() => _submitting = false);
    }
  }

  Future<void> submit() {
    if (_loadingExistingRights || _submitting) return Future.value();
    if (!_canEditExistingAdmin) {
      showToast(context, AppStringKeys.botPermFailed);
      return Future.value();
    }
    return _add();
  }

  Future<void> _addBotMember(int userId) async {
    try {
      await _query({
        '@type': 'addChatMembers',
        'chat_id': widget.chat.id,
        'user_ids': [userId],
      });
    } catch (e) {
      // 加人失败：可能是频道超过 200 人、Bot 被封禁、或缺少邀请成员权限。
      debugPrint('[Navo] addChatMembers failed: $e');
      throw _BotAddFailure(_stepFailureKey(e, AppStringKeys.botPermAddFailed));
    }
  }

  /// 用项目内已验证的 `chatAdministratorRights` 结构设置管理员权限。
  Future<void> _setAdmin(int userId) async {
    try {
      // 直接提交当前选择；不要把 Bot 旧有的 true 权限合并回来，否则用户
      // 关闭开关后无法撤销既有权限。
      final rights = Map<String, bool>.of(_perms);
      if (!_isChannel) {
        // 这些字段只适用于频道，群中按 TDLib 约定保持关闭。
        rights['can_manage_chat'] = true;
        rights['can_post_messages'] = false;
        rights['can_edit_messages'] = false;
        rights['can_manage_direct_messages'] = false;
      }
      await _query({
        '@type': 'setChatMemberStatus',
        'chat_id': widget.chat.id,
        'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
        'status': {
          '@type': 'chatMemberStatusAdministrator',
          'can_be_edited': true,
          'rights': AdminRightsKeys.toTd(rights),
        },
      });
    } catch (e) {
      // 提权失败：多半是缺少「添加新管理员」权限。
      debugPrint('[Navo] setChatMemberStatus failed: $e');
      throw _BotAddFailure(_stepFailureKey(e, AppStringKeys.botPermFailed));
    }
  }

  Future<void> _setMember(int userId) async {
    try {
      await _query({
        '@type': 'setChatMemberStatus',
        'chat_id': widget.chat.id,
        'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
        'status': {'@type': 'chatMemberStatusMember'},
      });
    } catch (e) {
      debugPrint('[Navo] demote bot failed: $e');
      throw _BotAddFailure(_stepFailureKey(e, AppStringKeys.botPermFailed));
    }
  }

  /// 区分「加人失败」「提权失败」与「权限不足」等真实原因。
  String _stepFailureKey(Object e, String fallbackKey) {
    if (e is TdError) {
      final m = e.message.toLowerCase();
      if (m.contains('chat not found') || m.contains('user not found')) {
        return AppStringKeys.botPermAddFailed;
      }
      if (m.contains('not enough rights') ||
          m.contains('administrator') ||
          m.contains('permission') ||
          m.contains('can\'t promote') ||
          m.contains('cannot promote')) {
        return AppStringKeys.botPermFailed;
      }
      if (e.code == 400 || e.code == 403) {
        return fallbackKey;
      }
    }
    return fallbackKey;
  }

  String _failureKey(Object e) {
    if (e is _BotAddFailure) return e.key;
    if (e is TdError) {
      final m = e.message.toLowerCase();
      if (m.contains('not enough rights') ||
          m.contains('administrator') ||
          m.contains('permission')) {
        return AppStringKeys.botPermFailed;
      }
    }
    return AppStringKeys.botPermAddFailed;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final canEdit =
        !_loadingExistingRights && !_submitting && _canEditExistingAdmin;
    // showGlassDialog already owns the constrained scroll viewport. Keeping a
    // second vertical Scrollable here makes macOS trackpad pan gestures compete
    // with the outer viewport, while dragging the inner scrollbar still works.
    // A single scroll owner keeps trackpad, wheel and thumb input in sync.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.botTitle} → ${widget.chat.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.footnote(c.textSecondary),
        ),
        const SizedBox(height: 12),
        if (_isChannel)
          Text(
            AppStrings.t(AppStringKeys.botPermChannelAdmin),
            style: AppTextStyle.callout(
              context.colors.action,
              weight: AppTextWeight.bold,
            ),
          )
        else
          NavoGlassSwitchTile(
            shape: DesktopRowStyle.shape,
            title: Text(
              AppStrings.t(AppStringKeys.botPermGroupAdmin),
              style: AppTextStyle.callout(c.textPrimary),
            ),
            value: _admin,
            onChanged: canEdit ? (v) => setState(() => _admin = v) : null,
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        const SizedBox(height: 4),
        if (_admin || _isChannel) ...[
          for (final key in _visibleKeys)
            if (key == 'can_post_stories')
              NavoGlassSwitchTile(
                shape: DesktopRowStyle.shape,
                value: _storiesOn,
                onChanged: canEdit
                    ? (v) => setState(() {
                        for (final storyKey in _storyKeys) {
                          _perms[storyKey] = v;
                        }
                      })
                    : null,
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  AppStrings.t(AppStringKeys.chatAdminRightManageStories),
                  style: AppTextStyle.callout(c.textPrimary),
                ),
              )
            else if (!_storyKeys.contains(key))
              NavoGlassSwitchTile(
                shape: DesktopRowStyle.shape,
                value: _perms[key] == true,
                onChanged: canEdit
                    ? (v) => setState(() => _perms[key] = v)
                    : null,
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  AppStrings.t(_labelFor(key)),
                  style: AppTextStyle.callout(
                    key == 'can_promote_members'
                        ? context.colors.danger
                        : c.textPrimary,
                  ),
                ),
              ),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              AppStrings.t(AppStringKeys.botPermMemberHint),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
      ],
    );
  }
}
