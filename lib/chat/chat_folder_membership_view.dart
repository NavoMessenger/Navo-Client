import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/navo_router.dart';
import '../components/app_icons.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../settings/chat_folder_editor_view.dart';
import '../settings/chat_folders_view.dart';
import '../tdlib/chat_folder_payload.dart';
import '../tdlib/chat_folder_rules.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/user_read_refresh.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';

class ChatFolderMembershipView extends StatefulWidget {
  const ChatFolderMembershipView({
    super.key,
    required this.chatId,
    this.client,
  });

  final int chatId;
  final TdClient? client;

  @override
  State<ChatFolderMembershipView> createState() =>
      _ChatFolderMembershipViewState();
}

class _FolderMembership {
  _FolderMembership({
    required this.id,
    required this.title,
    required this.folder,
    required this.selected,
    required this.autoSelected,
    required this.matchesAutomaticRules,
    this.editable = true,
  });

  final int id;
  final String title;
  Map<String, dynamic> folder;
  bool selected;
  bool autoSelected;
  final bool matchesAutomaticRules;
  final bool editable;
  bool saving = false;
}

class _ChatFolderMembershipViewState extends State<ChatFolderMembershipView> {
  late final _client = widget.client ?? TdClient.shared;
  final List<_FolderMembership> _folders = [];
  StreamSubscription<Map<String, dynamic>>? _subscription;
  Timer? _reloadDebounce;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _subscription = _client.subscribe().listen((update) {
      final affectsFolders =
          update.type == 'updateChatFolders' ||
          update.type == 'updateChatFolder';
      final affectsChatPosition =
          update.type == 'updateChatPosition' &&
          update.int64('chat_id') == widget.chatId;
      if ((affectsFolders || affectsChatPosition) && !_loading) {
        _scheduleReload();
      }
    });
    _load();
  }

  @override
  void dispose() {
    _reloadDebounce?.cancel();
    _subscription?.cancel();
    super.dispose();
  }

  void _scheduleReload() {
    _reloadDebounce?.cancel();
    _reloadDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted && !_loading) unawaited(_load(refresh: true));
    });
  }

  Future<void> _load({bool refresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final chat = await _client.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      }, refresh: refresh);
      final chatFacts = await _chatFacts(chat);
      final activeFolderIds = <int>{};
      for (final pos
          in chat.objects('positions') ?? const <Map<String, dynamic>>[]) {
        final list = pos.obj('list');
        if (list?.type == 'chatListFolder' && (pos.int64('order') ?? 0) > 0) {
          final id = list?.integer('chat_folder_id');
          if (id != null) activeFolderIds.add(id);
        }
      }

      final infos = await _chatFoldersUpdate();
      final raw =
          infos.objects('chat_folders') ??
          infos.objects('chat_folder_infos') ??
          const <Map<String, dynamic>>[];
      final loaded = <_FolderMembership>[];
      for (final info in raw) {
        final id = info.integer('id') ?? info.integer('chat_folder_id');
        if (id == null) continue;
        Map<String, dynamic>? folder;
        try {
          folder = await _client.query({
            '@type': 'getChatFolder',
            'chat_folder_id': id,
          }, refresh: refresh);
        } catch (_) {}
        if (folder == null) {
          loaded.add(
            _FolderMembership(
              id: id,
              title: _folderTitle(const <String, dynamic>{}, info, id),
              folder: const <String, dynamic>{},
              selected: activeFolderIds.contains(id),
              autoSelected: activeFolderIds.contains(id),
              matchesAutomaticRules: activeFolderIds.contains(id),
              editable: false,
            ),
          );
          continue;
        }
        final included = _ids(folder, 'included_chat_ids');
        final excluded = _ids(folder, 'excluded_chat_ids');
        final matchesAutomaticRules = matchesChatFolderRules(folder, chatFacts);
        final autoSelected =
            (matchesAutomaticRules || activeFolderIds.contains(id)) &&
            !included.contains(widget.chatId) &&
            !excluded.contains(widget.chatId);
        loaded.add(
          _FolderMembership(
            id: id,
            title: _folderTitle(folder, info, id),
            folder: folder,
            selected: included.contains(widget.chatId) || autoSelected,
            autoSelected: autoSelected,
            matchesAutomaticRules: matchesAutomaticRules,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _folders
          ..clear()
          ..addAll(loaded);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = AppStrings.t(AppStringKeys.chatInfoLoadFoldersFailed);
      });
    }
  }

  static Set<int> _ids(Map<String, dynamic> folder, String key) =>
      (folder.int64Array(key) ?? const <int>[]).toSet();

  Future<Map<String, dynamic>> _chatFoldersUpdate() async {
    final cached = _client.latestChatFoldersUpdate;
    if (cached != null) return cached;

    final nextUpdate = _client
        .subscribe()
        .firstWhere((update) => update.type == 'updateChatFolders')
        .timeout(const Duration(seconds: 3));
    final cachedAfterSubscribing = _client.latestChatFoldersUpdate;
    if (cachedAfterSubscribing != null) return cachedAfterSubscribing;
    return nextUpdate;
  }

  Future<ChatFolderFacts> _chatFacts(Map<String, dynamic> chat) async {
    final type = chat.obj('type');
    final typeName = type?.type;
    final isPrivate =
        typeName == 'chatTypePrivate' || typeName == 'chatTypeSecret';
    var isContact = false;
    var isBot = false;
    if (isPrivate) {
      final userId = type?.int64('user_id');
      if (userId != null) {
        try {
          final user = await _client.query({
            '@type': 'getUser',
            'user_id': userId,
          });
          isContact = user.boolean('is_contact') ?? false;
          isBot = user.obj('type')?.type == 'userTypeBot';
        } catch (_) {}
      }
    }
    var isArchived = false;
    for (final position
        in chat.objects('positions') ?? const <Map<String, dynamic>>[]) {
      if (position.obj('list')?.type == 'chatListArchive' &&
          (position.int64('order') ?? 0) > 0) {
        isArchived = true;
        break;
      }
    }
    return ChatFolderFacts(
      isPrivate: isPrivate,
      isContact: isContact,
      isBot: isBot,
      isGroup:
          typeName == 'chatTypeBasicGroup' ||
          (typeName == 'chatTypeSupergroup' &&
              !(type?.boolean('is_channel') ?? false)),
      isChannel:
          typeName == 'chatTypeSupergroup' &&
          (type?.boolean('is_channel') ?? false),
      isMuted:
          (chat.obj('notification_settings')?.integer('mute_for') ?? 0) > 0,
      isRead:
          (chat.integer('unread_count') ?? 0) == 0 &&
          !(chat.boolean('is_marked_as_unread') ?? false),
      isArchived: isArchived,
    );
  }

  static String _folderTitle(
    Map<String, dynamic> folder,
    Map<String, dynamic> info,
    int id,
  ) {
    final title =
        folder.str('title') ??
        folder.obj('title')?.str('text') ??
        folder.obj('name')?.obj('text')?.str('text') ??
        info.obj('name')?.obj('text')?.str('text') ??
        info.obj('title')?.str('text') ??
        info.str('title') ??
        info.str('name');
    return (title == null || title.isEmpty)
        ? AppStrings.t(AppStringKeys.chatInfoFolderName, {'value1': id})
        : title;
  }

  Future<void> _toggle(_FolderMembership item, bool value) async {
    if (!item.editable || item.saving || item.selected == value) return;
    setState(() {
      item.selected = value;
      item.saving = true;
    });

    final previous = Map<String, dynamic>.from(item.folder);
    var updated = _folderWithMembership(item, value);
    try {
      if (value) {
        await _client.query({
          '@type': 'addChatToList',
          'chat_id': widget.chatId,
          'chat_list': {'@type': 'chatListFolder', 'chat_folder_id': item.id},
        });
      } else {
        final latest = await _client.query({
          '@type': 'getChatFolder',
          'chat_folder_id': item.id,
        }, refresh: true);
        updated = _folderWithMembership(item, false, folder: latest);
        await _client.query({
          '@type': 'editChatFolder',
          'chat_folder_id': item.id,
          'folder': updated,
        });
      }
      if (!mounted) return;
      setState(() {
        item.folder = updated;
        item.autoSelected = false;
        item.saving = false;
      });
      _scheduleReload();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        item.folder = previous;
        item.selected = !value;
        item.saving = false;
      });
      showToast(context, AppStringKeys.topicPostContentActionFailed);
    }
  }

  Map<String, dynamic> _folderWithMembership(
    _FolderMembership item,
    bool include, {
    Map<String, dynamic>? folder,
  }) {
    final source = folder ?? item.folder;
    final included = _ids(source, 'included_chat_ids');
    final excluded = _ids(source, 'excluded_chat_ids');
    if (include) {
      included.add(widget.chatId);
      excluded.remove(widget.chatId);
    } else {
      included.remove(widget.chatId);
      if (item.matchesAutomaticRules || item.autoSelected) {
        excluded.add(widget.chatId);
      } else {
        excluded.remove(widget.chatId);
      }
    }

    return chatFolderPayloadFromExisting(
      source,
      includedChatIds: included,
      excludedChatIds: excluded,
    );
  }

  Future<void> _createFolder() async {
    final created = await NavoRouter.pushPage<bool>(
      context,
      ChatFolderEditorView(seedIncludedChatId: widget.chatId),
    );
    if (mounted && created == true) unawaited(_load(refresh: true));
  }

  Future<void> _openManager() async {
    final changes = PresentationChangeTracker<Object>();
    await NavoRouter.pushPage<void>(
      context,
      ChatFoldersView(changeTracker: changes),
    );
    PresentationChangeDiagnostics.recordClose(changed: changes.changed);
    if (mounted && changes.changed) unawaited(_load(refresh: true));
  }

  @override
  Widget build(BuildContext context) {
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.chatInfoChatFolders),
              onBack: () => Navigator.of(context).pop(),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _loading ? null : () => unawaited(_openManager()),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AppIcon(
                        HeroAppIcons.gear,
                        size: 22,
                        color: context.colors.textPrimary,
                      ),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _loading ? null : () => unawaited(_createFolder()),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AppIcon(
                        HeroAppIcons.plus,
                        size: 24,
                        color: context.colors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: NavoBusyIndicator())
                  : _body(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    final c = context.colors;
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: AppTextStyle.body(c.textSecondary)),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => runUserReadRefresh(() => unawaited(_load())),
              child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
            ),
          ],
        ),
      );
    }
    if (_folders.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.chatInfoNoFolders),
              style: AppTextStyle.body(c.textSecondary),
            ),
            const SizedBox(height: 12),
            CupertinoButton.filled(
              onPressed: _createFolder,
              child: Text(AppStrings.t(AppStringKeys.chatInfoNewFolder)),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
      children: [
        SettingsCard(
          children: [
            for (var i = 0; i < _folders.length; i++) ...[
              _folderRow(_folders[i]),
              if (i < _folders.length - 1) const InsetDivider(leadingInset: 50),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Text(
            AppStrings.t(AppStringKeys.chatInfoDisableExplicitFolderWarning),
            style: AppTextStyle.footnote(c.textTertiary),
          ),
        ),
      ],
    );
  }

  Widget _folderRow(_FolderMembership item) {
    final c = context.colors;
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            AppIcon(
              HeroAppIcons.folder,
              size: 22,
              color: context.colors.action,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.bodyLarge(c.textPrimary),
              ),
            ),
            if (item.saving)
              const SizedBox(
                width: 28,
                height: 28,
                child: Padding(
                  padding: EdgeInsets.all(5),
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                ),
              )
            else
              Opacity(
                opacity: item.editable ? 1 : 0.45,
                child: NavoGlassSwitch(
                  value: item.selected,
                  onChanged: item.editable
                      ? (value) => _toggle(item, value)
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
