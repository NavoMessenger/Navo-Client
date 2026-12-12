//
//  chat_folder_editor_view.dart
//
//  Full create/edit flow for a Telegram chat folder (rules, icon, color, chats).
//

import 'package:navo/components/page_layout.dart';
import 'package:navo/components/section_label.dart';
import 'dart:async';
import 'package:navo/theme/glass_surface_style.dart';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/chat_folder_payload.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

class ChatFolderEditorView extends StatefulWidget {
  const ChatFolderEditorView({
    super.key,
    this.folderId,
    this.seedIncludedChatId,
  });

  /// Null → create; non-null → edit.
  final int? folderId;
  final int? seedIncludedChatId;

  @override
  State<ChatFolderEditorView> createState() => _ChatFolderEditorViewState();
}

class _ChatFolderEditorViewState extends State<ChatFolderEditorView> {
  final _client = TdClient.shared;
  final _titleController = TextEditingController();

  var _loading = true;
  var _saving = false;
  String? _iconName;
  var _colorId = -1;
  var _includeContacts = false;
  var _includeNonContacts = false;
  var _includeBots = false;
  var _includeGroups = false;
  var _includeChannels = false;
  var _excludeMuted = false;
  var _excludeRead = false;
  var _excludeArchived = false;
  final Set<int> _included = {};
  final Set<int> _excluded = {};
  final Map<int, String> _chatTitles = {};
  Map<String, dynamic>? _loadedFolder;

  bool get _isEditing => widget.folderId != null;

  @override
  void initState() {
    super.initState();
    if (widget.seedIncludedChatId != null) {
      _included.add(widget.seedIncludedChatId!);
    }
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final id = widget.folderId;
    if (id == null) {
      if (mounted) setState(() => _loading = false);
      unawaited(_resolveTitles({..._included, ..._excluded}));
      return;
    }
    try {
      final folder = await _client.query({
        '@type': 'getChatFolder',
        'chat_folder_id': id,
      });
      _loadedFolder = folder;
      _titleController.text = chatFolderDisplayTitle(folder);
      _iconName = chatFolderIconName(folder);
      _colorId = folder.integer('color_id') ?? -1;
      _includeContacts = folder.boolean('include_contacts') ?? false;
      _includeNonContacts = folder.boolean('include_non_contacts') ?? false;
      _includeBots = folder.boolean('include_bots') ?? false;
      _includeGroups = folder.boolean('include_groups') ?? false;
      _includeChannels = folder.boolean('include_channels') ?? false;
      _excludeMuted = folder.boolean('exclude_muted') ?? false;
      _excludeRead = folder.boolean('exclude_read') ?? false;
      _excludeArchived = folder.boolean('exclude_archived') ?? false;
      _included
        ..clear()
        ..addAll(folder.int64Array('included_chat_ids') ?? const []);
      _excluded
        ..clear()
        ..addAll(folder.int64Array('excluded_chat_ids') ?? const []);
      if (widget.seedIncludedChatId != null) {
        _included.add(widget.seedIncludedChatId!);
        _excluded.remove(widget.seedIncludedChatId!);
      }
      await _resolveTitles({..._included, ..._excluded});
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.chatFoldersLoadFailed);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _resolveTitles(Set<int> ids) async {
    for (final id in ids) {
      if (_chatTitles.containsKey(id)) continue;
      try {
        final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
        final title = chat.str('title')?.trim();
        if (title != null && title.isNotEmpty) {
          _chatTitles[id] = title;
        }
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      showToast(context, AppStringKeys.chatInfoFolderNameLabel);
      return;
    }
    if (_saving) return;
    setState(() => _saving = true);
    final existing = _loadedFolder;
    final folder = existing != null
        ? chatFolderPayloadFromExisting(
            existing,
            titleOverride: title,
            iconNameOverride: _iconName,
            clearIcon: _iconName == null || _iconName!.isEmpty,
            colorIdOverride: _colorId,
            includedChatIds: _included,
            excludedChatIds: _excluded,
            excludeMutedOverride: _excludeMuted,
            excludeReadOverride: _excludeRead,
            excludeArchivedOverride: _excludeArchived,
            includeContactsOverride: _includeContacts,
            includeNonContactsOverride: _includeNonContacts,
            includeBotsOverride: _includeBots,
            includeGroupsOverride: _includeGroups,
            includeChannelsOverride: _includeChannels,
          )
        : buildChatFolderPayload(
            title: title,
            iconName: _iconName,
            colorId: _colorId,
            includedChatIds: _included,
            excludedChatIds: _excluded,
            excludeMuted: _excludeMuted,
            excludeRead: _excludeRead,
            excludeArchived: _excludeArchived,
            includeContacts: _includeContacts,
            includeNonContacts: _includeNonContacts,
            includeBots: _includeBots,
            includeGroups: _includeGroups,
            includeChannels: _includeChannels,
          );
    try {
      if (_isEditing) {
        await _client.query({
          '@type': 'editChatFolder',
          'chat_folder_id': widget.folderId,
          'folder': folder,
        });
      } else {
        await _client.query({'@type': 'createChatFolder', 'folder': folder});
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatFoldersSaveFailed, {
            'value1': e.toString(),
          }),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickChats({required bool forInclude}) async {
    final selected = forInclude
        ? Set<int>.from(_included)
        : Set<int>.from(_excluded);
    final result = await NavoRouter.pushPage<Set<int>>(
      context,
      _ChatFolderChatPickerPage(
        initiallySelected: selected,
        title: AppStrings.t(
          forInclude
              ? AppStringKeys.chatFoldersIncludeChats
              : AppStringKeys.chatFoldersExcludeChats,
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (forInclude) {
        _included
          ..clear()
          ..addAll(result);
        _excluded.removeAll(result);
      } else {
        _excluded
          ..clear()
          ..addAll(result);
        _included.removeAll(result);
      }
    });
    unawaited(_resolveTitles(result));
  }

  BoxDecoration get _card => BoxDecoration(
    color: surfaceFill(context),
    borderRadius: BorderRadius.circular(12),
    border: Border.all(color: surfaceBorder(context), width: AppMetric.divider),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(
                _isEditing
                    ? AppStringKeys.chatFoldersEditTitle
                    : AppStringKeys.chatInfoCreateFolderTitle,
              ),
              onBack: () => Navigator.of(context).pop(),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _saving || _loading ? null : () => unawaited(_save()),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          AppStrings.t(
                            _isEditing
                                ? AppStringKeys.confirmOk
                                : AppStringKeys.chatInfoCreate,
                          ),
                          style: AppTextStyle.body(
                            AppTheme.brand,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: CircularProgressIndicator.adaptive())
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xxl,
                          14,
                          AppSpacing.xxl,
                          28,
                        ),
                        children: [
                          _sectionLabel(
                            AppStrings.t(AppStringKeys.chatInfoFolderNameLabel),
                          ),
                          Container(
                            decoration: _card,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: TextField(
                              controller: _titleController,
                              maxLength: 12,
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                counterText: '',
                              ),
                              style: AppTextStyle.body(c.textPrimary),
                            ),
                          ),
                          const SizedBox(height: 16),
                          _sectionLabel(
                            AppStrings.t(AppStringKeys.chatFoldersIcon),
                          ),
                          Container(
                            decoration: _card,
                            padding: const EdgeInsets.all(10),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final name in kChatFolderIconNames)
                                  _iconChip(name),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          _sectionLabel(
                            AppStrings.t(AppStringKeys.chatFoldersColor),
                          ),
                          Container(
                            decoration: _card,
                            padding: const EdgeInsets.all(12),
                            child: Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final id in kChatFolderColorIds)
                                  _colorDot(id),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                            child: Text(
                              AppStrings.t(
                                AppStringKeys.chatFoldersColorPremiumHint,
                              ),
                              style: AppTextStyle.footnote(c.textSecondary),
                            ),
                          ),
                          const SizedBox(height: 16),
                          _sectionLabel(
                            AppStrings.t(AppStringKeys.chatFoldersIncludeTypes),
                          ),
                          _settingsCard(
                            children: [
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersIncludeContacts,
                                ),
                                _includeContacts,
                                (v) => setState(() => _includeContacts = v),
                              ),
                              const InsetDivider(leadingInset: 14),
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersIncludeNonContacts,
                                ),
                                _includeNonContacts,
                                (v) => setState(() => _includeNonContacts = v),
                              ),
                              const InsetDivider(leadingInset: 14),
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersIncludeBots,
                                ),
                                _includeBots,
                                (v) => setState(() => _includeBots = v),
                              ),
                              const InsetDivider(leadingInset: 14),
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersIncludeGroups,
                                ),
                                _includeGroups,
                                (v) => setState(() => _includeGroups = v),
                              ),
                              const InsetDivider(leadingInset: 14),
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersIncludeChannels,
                                ),
                                _includeChannels,
                                (v) => setState(() => _includeChannels = v),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _sectionLabel(
                            AppStrings.t(AppStringKeys.chatFoldersExcludeTypes),
                          ),
                          _settingsCard(
                            children: [
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersExcludeMuted,
                                ),
                                _excludeMuted,
                                (v) => setState(() => _excludeMuted = v),
                              ),
                              const InsetDivider(leadingInset: 14),
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersExcludeRead,
                                ),
                                _excludeRead,
                                (v) => setState(() => _excludeRead = v),
                              ),
                              const InsetDivider(leadingInset: 14),
                              _toggle(
                                AppStrings.t(
                                  AppStringKeys.chatFoldersExcludeArchived,
                                ),
                                _excludeArchived,
                                (v) => setState(() => _excludeArchived = v),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _chatIdSection(
                            title: AppStrings.t(
                              AppStringKeys.chatFoldersIncludeChats,
                            ),
                            ids: _included,
                            onEdit: () =>
                                unawaited(_pickChats(forInclude: true)),
                          ),
                          const SizedBox(height: 12),
                          _chatIdSection(
                            title: AppStrings.t(
                              AppStringKeys.chatFoldersExcludeChats,
                            ),
                            ids: _excluded,
                            onEdit: () =>
                                unawaited(_pickChats(forInclude: false)),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) => NavoSectionLabel(
    title: Text(text),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _toggle(String title, bool value, ValueChanged<bool> onChanged) {
    final c = context.colors;
    return NavoGlassSwitchTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      title: Text(title, style: AppTextStyle.body(c.textPrimary)),
      value: value,
      activeColor: AppTheme.brand,
      onChanged: onChanged,
    );
  }

  Widget _settingsCard({required List<Widget> children}) {
    return Material(
      color: surfaceFill(context),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: surfaceBorder(context),
            width: AppMetric.divider,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  Widget _iconChip(String name) {
    final selected = _iconName == name;
    final c = context.colors;
    return GestureDetector(
      onTap: () => setState(() => _iconName = selected ? null : name),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.brand.withValues(alpha: 0.16)
              : c.searchFill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.brand : surfaceBorder(context),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              chatFolderIconData(name),
              size: 14,
              color: selected ? AppTheme.brand : c.textPrimary,
            ),
            const SizedBox(width: 4),
            Text(
              name,
              style: AppTextStyle.caption(
                selected ? AppTheme.brand : c.textPrimary,
                weight: AppTextWeight.medium,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _colorDot(int id) {
    final selected = _colorId == id;
    final spec = chatFolderColorSpec(id);
    return GestureDetector(
      onTap: () => setState(() => _colorId = id),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: Color(spec.argb),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? readableForeground(
                    Color(spec.argb),
                    preferred: AppTheme.brand,
                    minimumContrast: 3,
                  )
                : Colors.white24,
            width: selected ? 2.5 : 1,
          ),
        ),
        child: id < 0
            ? Icon(
                Icons.block,
                size: 14,
                color: readableForeground(
                  Color(spec.argb),
                ).withValues(alpha: 0.9),
              )
            : null,
      ),
    );
  }

  Widget _chatIdSection({
    required String title,
    required Set<int> ids,
    required VoidCallback onEdit,
  }) {
    final c = context.colors;
    return _settingsCard(
      children: [
        ListTile(
          shape: DesktopRowStyle.shape,
          title: Text(title, style: AppTextStyle.body(c.textPrimary)),
          trailing: AppIcon(
            HeroAppIcons.chevronRight,
            size: AppIconSize.chevron,
            color: c.textTertiary,
          ),
          onTap: onEdit,
        ),
        if (ids.isNotEmpty) ...[
          const InsetDivider(leadingInset: 14),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Text(
              ids.map((id) => _chatTitles[id] ?? '#$id').join(' · '),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
        ],
      ],
    );
  }
}

class _ChatFolderChatPickerPage extends StatefulWidget {
  const _ChatFolderChatPickerPage({
    required this.initiallySelected,
    required this.title,
  });

  final Set<int> initiallySelected;
  final String title;

  @override
  State<_ChatFolderChatPickerPage> createState() =>
      _ChatFolderChatPickerPageState();
}

class _ChatFolderChatPickerPageState extends State<_ChatFolderChatPickerPage> {
  final _client = TdClient.shared;
  var _loading = true;
  final List<ChatSummary> _chats = [];
  late final Set<int> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<int>.from(widget.initiallySelected);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final res = await _client.query({
        '@type': 'getChats',
        'chat_list': {'@type': 'chatListMain'},
        'limit': 200,
      });
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      final loaded = <ChatSummary>[];
      for (final id in ids) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          final parsed = TDParse.chat(chat);
          if (parsed != null) loaded.add(parsed);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _chats
          ..clear()
          ..addAll(loaded);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: widget.title,
              onBack: () => Navigator.of(context).pop(),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(_selected),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    AppStrings.t(AppStringKeys.chatInfoCreate),
                    style: AppTextStyle.body(
                      AppTheme.brand,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: CircularProgressIndicator.adaptive())
                    : Material(
                        color: surfaceFill(context),
                        child: ListView.builder(
                          itemCount: _chats.length,
                          itemBuilder: (context, index) {
                            final chat = _chats[index];
                            final selected = _selected.contains(chat.id);
                            return CheckboxListTile(
                              value: selected,
                              activeColor: AppTheme.brand,
                              title: Text(
                                chat.title,
                                style: AppTextStyle.body(c.textPrimary),
                              ),
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selected.add(chat.id);
                                  } else {
                                    _selected.remove(chat.id);
                                  }
                                });
                              },
                            );
                          },
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
