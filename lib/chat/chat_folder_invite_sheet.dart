import 'dart:async';

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

/// Preserve TDLib's order while excluding chats already present in the folder.
List<int> selectedChatFolderInviteIds(
  Map<String, dynamic> info,
  Set<int> selected,
) => [
  for (final id in info.int64Array('missing_chat_ids') ?? const <int>[])
    if (selected.contains(id)) id,
];

/// The invite preview is deliberately driven by TDLib's missing/added IDs.
/// Only missing chats can be selected; already-added chats stay visible.
Future<void> showChatFolderInviteSheet(
  BuildContext context, {
  required String inviteLink,
  required Map<String, dynamic> info,
  required int accountSlot,
  required int clientId,
  required int recoveryGeneration,
}) => showGlassSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _ChatFolderInviteSheet(
    inviteLink: inviteLink,
    info: info,
    accountSlot: accountSlot,
    clientId: clientId,
    recoveryGeneration: recoveryGeneration,
  ),
);

class _ChatFolderInviteSheet extends StatefulWidget {
  const _ChatFolderInviteSheet({
    required this.inviteLink,
    required this.info,
    required this.accountSlot,
    required this.clientId,
    required this.recoveryGeneration,
  });

  final String inviteLink;
  final Map<String, dynamic> info;
  final int accountSlot;
  final int clientId;
  final int recoveryGeneration;

  @override
  State<_ChatFolderInviteSheet> createState() => _ChatFolderInviteSheetState();
}

class _ChatFolderInviteSheetState extends State<_ChatFolderInviteSheet> {
  late final List<int> _missing =
      widget.info.int64Array('missing_chat_ids') ?? [];
  late final List<int> _added = widget.info.int64Array('added_chat_ids') ?? [];
  late final Set<int> _selected = _missing.toSet();
  final Map<int, Map<String, dynamic>> _chats = {};
  bool _submitting = false;

  bool get _sessionIsCurrent =>
      TdClient.shared.recoveryGeneration == widget.recoveryGeneration &&
      TdClient.shared.activeSlot == widget.accountSlot &&
      TdClient.shared.isClientActiveForSlot(
        widget.accountSlot,
        widget.clientId,
      );

  String get _title {
    final folder = widget.info.obj('chat_folder_info');
    return folder?.obj('name')?.obj('text')?.str('text') ??
        folder?.str('title') ??
        AppStrings.t('chatFolderInviteAdd');
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadChats());
  }

  Future<void> _loadChats() async {
    final ids = [..._missing, ..._added];
    for (var start = 0; start < ids.length; start += 8) {
      if (!_sessionIsCurrent || !mounted) return;
      final batch = ids.skip(start).take(8);
      await Future.wait(
        batch.map((id) async {
          try {
            final chat = await TdClient.shared.runWithClient(
              widget.clientId,
              () => TdClient.shared.query({'@type': 'getChat', 'chat_id': id}),
            );
            if (_sessionIsCurrent && mounted) {
              setState(() => _chats[id] = chat);
            }
          } catch (_) {
            // Keep the selectable row even if a preview is unavailable.
          }
        }),
      );
    }
  }

  Future<void> _add() async {
    if (_submitting || !_sessionIsCurrent || _selected.isEmpty) return;
    setState(() => _submitting = true);
    try {
      await TdClient.shared.runWithClient(widget.clientId, () async {
        if (!_sessionIsCurrent) return;
        await TdClient.shared.query({
          '@type': 'addChatFolderByInviteLink',
          'invite_link': widget.inviteLink,
          'chat_ids': selectedChatFolderInviteIds(widget.info, _selected),
        });
      });
      if (mounted && _sessionIsCurrent) Navigator.of(context).pop();
    } catch (_) {
      if (mounted && _sessionIsCurrent) {
        showToast(context, AppStrings.t('chatFolderInviteFailed'));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final count = _missing.length + _added.length;
    final height = MediaQuery.sizeOf(context).height;
    return SizedBox(
      height: (height * 0.82).clamp(340.0, 760.0),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 20, 6),
            child: Row(
              children: [
                NavoGlassIconButton(
                  tooltip: AppStrings.t('chatFolderInviteClose'),
                  onPressed: _submitting
                      ? null
                      : () => Navigator.of(context).pop(),
                  icon: const Icon(NavoGlyph.xmark),
                ),
                Expanded(
                  child: Text(
                    AppStrings.t('chatFolderInviteAdd'),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.title(colors.textPrimary),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Text(
              _title,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.body(context.colors.action),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(
              AppStrings.t('chatFolderInvitePrompt'),
              textAlign: TextAlign.center,
              style: AppTextStyle.body(colors.textSecondary),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t('chatFolderInviteSelected', {
                      'value1': '${_selected.length}',
                      'value2': '$count',
                    }),
                    style: AppTextStyle.footnote(colors.textSecondary),
                  ),
                ),
                TextButton(
                  onPressed: _submitting || _missing.isEmpty
                      ? null
                      : () {
                          setState(() {
                            if (_selected.length == _missing.length) {
                              _selected.clear();
                            } else {
                              _selected.addAll(_missing);
                            }
                          });
                        },
                  child: Text(
                    AppStrings.t(
                      _selected.length == _missing.length
                          ? 'chatFolderInviteDeselectAll'
                          : 'chatFolderInviteSelectAll',
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: count,
              itemBuilder: (context, index) {
                final missing = index < _missing.length;
                final id = missing
                    ? _missing[index]
                    : _added[index - _missing.length];
                final chat = _chats[id];
                final title =
                    chat?.str('title') ?? AppStrings.t('chatFolderInviteChat');
                final type = chat?.obj('type')?.type;
                final channel =
                    type == 'chatTypeSupergroup' &&
                    (chat?.obj('type')?.boolean('is_channel') ?? false);
                final selected = missing ? _selected.contains(id) : true;
                void toggle() => setState(() {
                  if (selected) {
                    _selected.remove(id);
                  } else {
                    _selected.add(id);
                  }
                });
                return InkWell(
                  onTap: !missing || _submitting ? null : toggle,
                  borderRadius: DesktopRowStyle.borderRadius,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        Checkbox(
                          value: selected,
                          onChanged: !missing || _submitting
                              ? null
                              : (_) => toggle(),
                          activeColor: context.colors.action,
                          checkColor: context.colors.onAction,
                        ),
                        const SizedBox(width: 4),
                        PhotoAvatar(
                          title: title,
                          photo: TDParse.smallPhoto(chat?.obj('photo')),
                          size: 42,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.body(colors.textPrimary),
                              ),
                              Text(
                                AppStrings.t(
                                  !missing
                                      ? 'chatFolderInviteAlreadyAdded'
                                      : channel
                                      ? 'chatFolderInviteChannel'
                                      : 'chatFolderInviteGroup',
                                ),
                                style: AppTextStyle.footnote(
                                  colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: SizedBox(
              width: double.infinity,
              child: NavoGlassButton(
                prominent: true,
                onPressed:
                    _selected.isEmpty || _submitting || !_sessionIsCurrent
                    ? null
                    : () => unawaited(_add()),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(AppStrings.t('chatFolderInviteAdd')),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
