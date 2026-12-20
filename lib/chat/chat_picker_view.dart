import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../channels/forum_topic_controller.dart';
import '../chats/chat_list_view_model.dart';
import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/confirm_dialog.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'chat_picker_search.dart';
import 'forward_options.dart';

class ChatPickerResult {
  const ChatPickerResult({required this.chat, required this.forwardOptions});

  final ChatSummary chat;
  final ForwardOptions forwardOptions;
}

class ChatPickerView extends StatefulWidget {
  const ChatPickerView({
    super.key,
    this.title = AppStringKeys.chatPickerChooseChat,
    this.client,
    this.forwardFrom,
    this.forwardIds = const [],
    this.hasCaption = true,
    this.alwaysReturnPickerResult = false,
    this.chatFilter,
    this.initiallySelected,
  });
  final String title;
  final Set<int>? initiallySelected;
  final TdClient? client;
  final int? forwardFrom;
  final List<int> forwardIds;
  final bool hasCaption;
  bool get showForwardOptions => forwardFrom != null;

  /// 不显示转发选项，但仍以 ChatPickerResult 返回（如“添加 Bot 到聊天”场景）。
  final bool alwaysReturnPickerResult;

  /// When set, only chats for which this returns true are listed.
  final bool Function(ChatSummary chat)? chatFilter;

  @override
  State<ChatPickerView> createState() => _ChatPickerViewState();
}

class _ChatPickerViewState extends State<ChatPickerView> {
  late final TdClient _client = widget.client ?? TdClient.shared;
  late final ChatListViewModel _vm = ChatListViewModel(client: _client);
  final _topics = <int, ForumTopicItem>{};
  bool _sending = false;
  final _controller = TextEditingController();

  final _scroll = ScrollController();
  final _comment = TextEditingController();
  late final _checked = <int>{...?widget.initiallySelected};
  final _selected = <int, ChatSummary>{};
  final _contacts = <int, Contact>{};
  final _found = <int, ChatSummary>{};
  final _matchedContacts = <int, Contact>{};
  final _usernames = <int, List<String>>{};
  final _excluded = <int>{};
  late final int _slot;
  late final int _clientId;
  late final StreamSubscription<int> _accountChanges;
  Timer? _debounce;
  List<int>? _contactIds;
  int _contactOffset = 0;
  int _page = 0;
  int _revision = 0;
  bool _loading = false, _searching = false, _busy = false;
  bool _loadError = false, _searchError = false;
  String _query = '';
  bool _removeCaption = false, _removeSender = false;

  bool get _current =>
      mounted && _client.isClientActiveForSlot(_slot, _clientId);
  bool get _hasMore =>
      _vm.pickerHasMore ||
      (widget.initiallySelected == null &&
          (_contactIds == null || _contactOffset < _contactIds!.length));

  @override
  void initState() {
    super.initState();
    _slot = _client.activeSlot;
    _clientId = _client.requestClientId;
    _accountChanges = _client.onActiveClientChanged.listen((_) {
      if (mounted && !_current && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    });
    _vm.addListener(_onModel);
    _vm.onAppear();
  }

  Future<Map<String, dynamic>> _read(Map<String, dynamic> request) async {
    if (!_current) throw StateError('Account changed');
    return _client.queryTo(
      request,
      _clientId,
      timeout: request.type?.startsWith('search') == true
          ? const Duration(seconds: 10)
          : const Duration(seconds: 45),
    );
  }

  void _onModel() {
    if (!_current) return;
    setState(() {});
  }

  Future<void> _nextPage() async {
    if (_loading || !_current || _query.isNotEmpty || !_hasMore) return;
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      if (_vm.pickerHasMore) {
        await _vm.loadPickerPage();
      } else {
        _contactIds ??=
            (await _read({'@type': 'getContacts'})).int64Array('user_ids') ??
            [];
        final ids = _contactIds!.skip(_contactOffset).take(60).toList();
        await _resolve(
          ids.where((id) {
            final chat = _vm.chatById(id);
            return chat == null ||
                (chat.order == 0 &&
                    chat.archiveOrder == 0 &&
                    !chat.isSavedMessages);
          }).toList(),
          true,
          () => _current,
          _contacts,
        );
        _contactOffset += ids.length;
      }
    } catch (_) {
      _loadError = true;
    } finally {
      if (_current) {
        setState(() {
          _loading = false;
          _page++;
        });
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _accountChanges.cancel();
    _vm.removeListener(_onModel);
    _vm.dispose();
    _controller.dispose();
    _scroll.dispose();
    _comment.dispose();
    super.dispose();
  }

  bool _accept(ChatSummary chat) =>
      (!widget.showForwardOptions ||
          (!chat.peerIsDeleted &&
              !chat.isMtprotoProxySponsored &&
              !_excluded.contains(chat.id))) &&
      (widget.chatFilter?.call(chat) ?? true);

  List<_PickerEntry> get _filtered {
    final q = _query.toLowerCase();
    final result = <int, _PickerEntry>{};
    void add(ChatSummary chat, {bool hit = false}) {
      if (result.containsKey(chat.id) || !_accept(chat)) return;
      final entry = _PickerEntry.chat(
        chat,
        _usernames[chat.id] ??
            (q.isEmpty
                ? null
                : (_matchedContacts[chat.id] ?? _contacts[chat.id])
                      ?.usernames) ??
            const [],
      );
      if (hit || q.isEmpty || entry.matches(q)) result[chat.id] = entry;
    }

    final saved = _vm.savedMessages;
    if (saved != null) add(saved);
    for (final chat in _vm.chats.followedBy(_vm.archived)) {
      add(chat);
    }
    for (final chat in _found.values) {
      add(chat, hit: true);
    }
    final entries = result.values.toList();
    final savedIndex = entries.indexWhere(
      (e) => e.chat?.isSavedMessages == true,
    );
    if (savedIndex > 0) entries.insert(0, entries.removeAt(savedIndex));
    for (final contact in {..._contacts, ..._matchedContacts}.values) {
      if (result.containsKey(contact.id)) continue;
      final entry = _PickerEntry.contact(contact);
      if (q.isNotEmpty &&
          !_matchedContacts.containsKey(contact.id) &&
          !entry.matches(q)) {
        continue;
      }
      if (widget.chatFilter != null &&
          !widget.chatFilter!(
            ChatSummary(
              id: contact.id,
              title: contact.name,
              lastMessage: '',
              lastMessageId: 0,
              date: 0,
              unreadCount: 0,
              order: 0,
              isMuted: false,
              kind: ChatKind.privateChat,
              peerUserId: contact.id,
            ),
          )) {
        continue;
      }
      entries.add(entry);
    }
    return entries;
  }

  void _changed(String text) {
    _debounce?.cancel();
    final revision = ++_revision;
    final term = pickerQuery(text);
    setState(() {
      _query = term;
      _found.clear();
      _matchedContacts.clear();
      _searchError = false;
      _searching = term.isNotEmpty;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (term.isEmpty) {
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      bool current() => _current && revision == _revision;
      if (!current()) return;
      try {
        await searchPickerTargets(
          text,
          query: _read,
          existingChatsOnly: widget.initiallySelected != null,
          current: current,
          append: (ids, contacts) =>
              _resolve(ids, contacts, current, _matchedContacts),
        );
      } catch (_) {
        if (current()) _searchError = true;
      } finally {
        if (current()) setState(() => _searching = false);
      }
    });
  }

  Future<void> _resolve(
    List<int> ids,
    bool contacts,
    bool Function() current,
    Map<int, Contact> users,
  ) async {
    for (var start = 0; start < ids.length && current(); start += 8) {
      await Future.wait(
        ids.skip(start).take(8).map((id) async {
          if (id == 0 ||
              (contacts ? users.containsKey(id) : _found.containsKey(id))) {
            return;
          }
          try {
            if (contacts) {
              final user = await _read({'@type': 'getUser', 'user_id': id});
              if (!current() || user.obj('type')?.type == 'userTypeDeleted') {
                return;
              }
              users[id] = Contact(
                id: id,
                name: TDParse.userName(user),
                usernames: TDParse.allActiveUsernames(user),
                statusText: TDParse.userStatus(user),
                photo: TDParse.smallPhoto(user.obj('profile_photo')),
                isOnline: TDParse.isUserOnline(user),
              );
              return;
            }
            final raw = await _read({'@type': 'getChat', 'chat_id': id});
            final chat = TDParse.chat(raw);
            if (!current() || chat == null) return;
            if (widget.showForwardOptions &&
                !await canForwardToChat(raw, _read)) {
              if (current()) _excluded.add(id);
              return;
            }
            if (!current()) return;
            chat.isSavedMessages = _vm.savedMessages?.id == id;
            if (chat.peerUserId != null && chat.kind != ChatKind.secret) {
              final user = await _read({
                '@type': 'getUser',
                'user_id': chat.peerUserId,
              });
              if (!current()) return;
              chat.peerIsDeleted = user.obj('type')?.type == 'userTypeDeleted';
              chat.peerIsBot = user.obj('type')?.type == 'userTypeBot';
              if (chat.peerIsBot) chat.kind = ChatKind.bot;
              _usernames[id] = TDParse.allActiveUsernames(user);
            } else if (raw.obj('type')?.int64('supergroup_id')
                case final int groupId) {
              final group = _client.cachedRead({
                '@type': 'getSupergroup',
                'supergroup_id': groupId,
              }, clientId: _clientId);
              _usernames[id] = TDParse.allActiveUsernames(group);
            }
            _found[id] = chat;
          } catch (_) {
            if (current() && _query.isNotEmpty) _searchError = true;
          }
        }),
      );
      if (current()) setState(() {});
    }
  }

  Future<void> _pick(_PickerEntry entry) async {
    if (!_current || _busy) return;
    if (widget.initiallySelected != null) {
      setState(() {
        if (!_checked.remove(entry.id)) _checked.add(entry.id);
      });
      return;
    }
    if (_selected.containsKey(entry.id)) {
      setState(() => _selected.remove(entry.id));
      return;
    }
    setState(() => _busy = true);
    try {
      var chat = entry.chat;
      if (chat == null) {
        final raw = await _read({
          '@type': 'createPrivateChat',
          'user_id': entry.id,
          'force': false,
        });
        chat = TDParse.chat(raw);
      }
      if (!mounted || !_current || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (chat == null || !_accept(chat)) throw StateError('Unavailable chat');
      if (widget.showForwardOptions) {
        if (chat.kind == ChatKind.group || chat.kind == ChatKind.channel) {
          final raw = await _read({'@type': 'getChat', 'chat_id': chat.id});
          final groupId = raw.obj('type')?.int64('supergroup_id');
          if (groupId != null && chat.kind == ChatKind.group) {
            final group = await _read({
              '@type': 'getSupergroup',
              'supergroup_id': groupId,
            });
            chat.isForum = group.boolean('is_forum') ?? chat.isForum;
          }
          if (!await canForwardToChat(raw, _read)) {
            if (mounted && _current) {
              _excluded.add(chat.id);
              showToast(context, AppStrings.t('forwardNoPermission'));
            }
            return;
          }
        }
        if (!mounted || !_current) return;
        final target = chat;
        _topics.remove(target.id);
        if (target.isForum && target.kind == ChatKind.group) {
          FocusScope.of(context).unfocus();
          final topic = await showGlassModalPanel<ForumTopicItem>(
            context: context,
            maxWidth: 520,
            builder: (_) => _ForwardTopics(chatId: target.id),
          );
          if (!mounted || !_current || topic == null) return;
          _topics[target.id] = topic;
        }
        setState(() => _selected[target.id] = target);
        if (_controller.text.isNotEmpty) {
          _controller.clear();
          _changed('');
          FocusScope.of(context).unfocus();
        }
      } else if (widget.alwaysReturnPickerResult) {
        Navigator.of(context).pop(
          ChatPickerResult(chat: chat, forwardOptions: const ForwardOptions()),
        );
      } else {
        Navigator.of(context).pop(chat);
      }
    } catch (error) {
      if (mounted && _current) {
        showToast(context, AppStrings.t('broadcastoperationFailed'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_busy || !_current || _selected.isEmpty || widget.forwardIds.isEmpty) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _sending = true;
    });
    final targets = _selected.values.toList();
    final comment = _comment.text.trim();
    final options = ForwardOptions(
      removeCaption: _removeCaption,
      removeSender: _removeSender,
    );
    for (final target in targets) {
      if (!_current) return;
      try {
        final topic = _topics[target.id];
        final topicId = topic == null
            ? null
            : {'@type': 'messageTopicForum', 'forum_topic_id': topic.id};
        await submitForward(
          query: _read,
          topicId: topicId,
          targetChatId: target.id,
          fromChatId: widget.forwardFrom!,
          messageIds: widget.forwardIds,
          options: options,
          secret: target.kind == ChatKind.secret,
        );
        if (!_current) return;
        _selected.remove(target.id);
        if (comment.isNotEmpty) {
          await _read({
            '@type': 'sendMessage',
            'chat_id': target.id,
            'topic_id': ?topicId,
            'input_message_content': {
              '@type': 'inputMessageText',
              'text': {'@type': 'formattedText', 'text': comment},
            },
          });
        }
      } catch (error) {
        if (!mounted || !_current) return;
        final commentFailed = !_selected.containsKey(target.id);
        if (error is ForwardIncomplete && error.sent > 0) {
          _selected.remove(target.id);
        }
        setState(() {
          _busy = false;
          _sending = false;
        });
        showToast(
          context,
          commentFailed
              ? AppStrings.t('forwardCommentFailed')
              : isForwardProtectedError(error)
              ? AppStringKeys.chatForwardProtected
              : AppStrings.t(AppStringKeys.chatForwardFailed, {
                  'value1': '${target.title} · $error',
                }),
        );
        return;
      }
    }
    if (mounted && _current && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(
        targets
            .map(
              (chat) => chat.isSavedMessages
                  ? AppStrings.t(AppStringKeys.savedMessagesTitle)
                  : chat.title,
            )
            .join(', '),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final availableHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    final rows = _filtered;
    final loading = _query.isEmpty ? _loading : _searching;
    final error = _query.isEmpty ? _loadError : _searchError;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(availableHeight),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.zero,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: rows.length + 1,
                itemBuilder: (context, i) {
                  if (i < rows.length) return _row(rows[i]);
                  if (loading || error || (_query.isEmpty && _hasMore)) {
                    return AutoPaginationTrigger(
                      hasMore: _query.isEmpty && _hasMore,
                      loading: loading,
                      failed: error,
                      pageKey: _page,
                      scopeKey: _revision,
                      onLoadMore: _nextPage,
                      onRetry: () {
                        if (_query.isEmpty) {
                          unawaited(_nextPage());
                        } else {
                          _changed(_controller.text);
                        }
                      },
                    );
                  }
                  if (rows.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          AppStrings.t(AppStringKeys.chatsSearchNoResults),
                        ),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ),
            if (_selected.isNotEmpty)
              SafeArea(
                top: false,
                minimum: const EdgeInsets.all(10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (availableHeight > 300)
                      SizedBox(
                        height: 42,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final chat in _selected.values)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: InputChip(
                                  label: Text(
                                    chat.isSavedMessages
                                        ? AppStrings.t(
                                            AppStringKeys.savedMessagesTitle,
                                          )
                                        : _topics.containsKey(chat.id)
                                        ? '${chat.title} · ${_topics[chat.id]!.name}'
                                        : chat.title,
                                  ),
                                  onDeleted: _busy
                                      ? null
                                      : () => setState(
                                          () => _selected.remove(chat.id),
                                        ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _comment,
                            enabled: !_busy,
                            minLines: 1,
                            maxLines: availableHeight > 420 ? 3 : 1,
                            decoration: InputDecoration(
                              hintText: AppStrings.t('forwardComment'),
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: _busy ? null : _send,
                          icon: _sending
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator.adaptive(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send_rounded),
                          label: Text(
                            '${AppStrings.t(AppStringKeys.composerSend)} (${_selected.length})',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(double availableHeight) {
    return Column(
      children: [
        if (availableHeight > 240 || widget.initiallySelected != null)
          NavHeader(
            title: widget.title,
            trailing: widget.initiallySelected == null
                ? null
                : TextButton(
                    onPressed: () {
                      if (_current) Navigator.of(context).pop(_checked);
                    },
                    child: Text(
                      '${AppStrings.t(AppStringKeys.addMembersDone)} (${_checked.length})',
                    ),
                  ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: _searchPill(),
        ),
        if (widget.showForwardOptions && availableHeight > 360)
          _forwardOptions(),
      ],
    );
  }

  Widget _searchPill() {
    final c = context.colors;
    return glassSurface(
      semantic: GlassSemantic.control,
      borderRadius: BorderRadius.circular(AppRadius.control + 2),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            AppIcon(
              HeroAppIcons.magnifyingGlass,
              size: AppIconSize.md,
              color: c.textTertiary,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: TextField(
                controller: _controller,
                autocorrect: false,
                style: AppTextStyle.body(c.textPrimary),
                decoration: InputDecoration(
                  hintText: AppStrings.t(AppStringKeys.topicChatSearch),
                  hintStyle: AppTextStyle.body(c.textTertiary),
                  border: InputBorder.none,
                  isCollapsed: true,
                ),
                onChanged: _changed,
                enabled: !_busy,
              ),
            ),
            if (_controller.text.isNotEmpty)
              IconButton(
                onPressed: () {
                  _controller.clear();
                  _changed('');
                },
                icon: const Icon(Icons.cancel_rounded),
              ),
          ],
        ),
      ),
    );
  }

  Widget _forwardOptions() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: glassSurface(
        enableBlur: false,
        borderRadius: BorderRadius.circular(10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            if (widget.hasCaption)
              Expanded(
                child: _forwardOption(
                  label: AppStringKeys.chatForwardRemoveCaption,
                  selected: _removeCaption,
                  onTap: () {
                    setState(() {
                      _removeCaption = !_removeCaption;
                      if (_removeCaption) _removeSender = true;
                    });
                  },
                ),
              ),
            if (widget.hasCaption) const SizedBox(width: 10),
            Expanded(
              child: _forwardOption(
                label: AppStringKeys.chatForwardRemoveSender,
                selected: _removeSender,
                onTap: () {
                  setState(() {
                    _removeSender = !_removeSender;
                    if (!_removeSender) _removeCaption = false;
                  });
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _forwardOption({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _busy ? null : onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: selected ? c.linkBlue : c.searchFill,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: selected ? c.linkBlue : c.divider),
            ),
            child: selected
                ? AppIcon(
                    HeroAppIcons.check,
                    size: 14,
                    color: readableForeground(c.linkBlue),
                  )
                : null,
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label.l10n(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote(
                c.textPrimary,
                weight: AppTextWeight.medium,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(_PickerEntry entry) {
    final c = context.colors;
    final circleGroups = context.watch<ThemeController>().circularGroupAvatars;
    final title = entry.title;
    final saved = entry.chat?.isSavedMessages == true;
    return Semantics(
      selected:
          (_selected.containsKey(entry.id) || _checked.contains(entry.id)),
      button: true,
      child: InkWell(
        onTap: _busy ? null : () => _pick(entry),
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              if (saved)
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.brand,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: AppIcon(
                    HeroAppIcons.thumbtack,
                    size: 20,
                    color: AppTheme.brandForeground,
                  ),
                )
              else
                PhotoAvatar(
                  title: title,
                  photo: entry.photo,
                  size: 44,
                  square: entry.squareAvatar && !circleGroups,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.bodyLarge(
                        c.textPrimary,
                        weight: saved
                            ? AppTextWeight.semibold
                            : AppTextWeight.medium,
                      ),
                    ),
                    if (entry.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        entry.subtitle,
                        maxLines: entry.usernames.isEmpty ? 1 : null,
                        overflow: entry.usernames.isEmpty
                            ? TextOverflow.ellipsis
                            : TextOverflow.clip,
                        style: AppTextStyle.caption(c.textTertiary),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.showForwardOptions || widget.initiallySelected != null)
                Icon(
                  (_selected.containsKey(entry.id) ||
                          _checked.contains(entry.id))
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color:
                      (_selected.containsKey(entry.id) ||
                          _checked.contains(entry.id))
                      ? c.linkBlue
                      : c.textTertiary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PickerEntry {
  const _PickerEntry.chat(this.chat, this.usernames) : contact = null;
  _PickerEntry.contact(Contact user)
    : contact = user,
      chat = null,
      usernames = user.usernames;
  final List<String> usernames;
  int get id => chat?.id ?? contact!.id;

  final ChatSummary? chat;
  final Contact? contact;

  String get title {
    if (chat?.isSavedMessages == true) {
      return AppStrings.t(AppStringKeys.savedMessagesTitle);
    }
    return chat?.title ?? contact?.name ?? '';
  }

  TdFileRef? get photo => chat?.photo ?? contact?.photo;
  bool get squareAvatar => chat?.usesSquareAvatar ?? false;

  String get subtitle => usernames.isNotEmpty
      ? TDParse.usernameLabel(usernames)
      : contact?.statusText ?? chat?.lastMessage ?? '';

  bool matches(String query) {
    return [
      title,
      chat?.title,
      ...usernames,
      if (chat?.isSavedMessages == true) 'Saved Messages 收藏夹 我的收藏',
    ].whereType<String>().any((value) => value.toLowerCase().contains(query));
  }
}

class _ForwardTopics extends StatefulWidget {
  const _ForwardTopics({required this.chatId});
  final int chatId;
  @override
  State<_ForwardTopics> createState() => _ForwardTopicsState();
}

class _ForwardTopicsState extends State<_ForwardTopics> {
  final controller = ForumTopicController.shared;
  String filter = '';
  @override
  void initState() {
    super.initState();
    unawaited(controller.load(widget.chatId));
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.chatId;
    return Material(
      color: opaqueSurfaceColor(context),
      child: Column(
        children: [
          NavHeader(title: AppStrings.t(AppStringKeys.forumTopicSelectHint)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: InputDecoration(
                hintText: AppStrings.t(AppStringKeys.topicChatSearch),
              ),
              onChanged: (text) =>
                  setState(() => filter = text.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final topics = controller
                    .topicsOf(id)
                    .where(
                      (t) =>
                          !t.isHidden && t.name.toLowerCase().contains(filter),
                    )
                    .toList();
                return ListView.builder(
                  itemCount: topics.length + 1,
                  itemBuilder: (context, i) {
                    if (i == topics.length) {
                      if (controller.isLoading(id) ||
                          controller.isLoadingMore(id)) {
                        return const Center(
                          child: CircularProgressIndicator.adaptive(),
                        );
                      }
                      if (controller.canLoadMore(id)) {
                        return AutoPaginationTrigger(
                          hasMore: true,
                          loading: controller.isLoadingMore(id),
                          failed: controller.loadMoreFailed(id),
                          pageKey: controller.paginationKey(id),
                          scopeKey: filter,
                          onLoadMore: () => controller.loadMore(id),
                        );
                      }
                      if (topics.isEmpty) {
                        return Center(
                          child: TextButton(
                            onPressed: () => controller.refresh(id),
                            child: Text(AppStrings.t('mediaTaskRetry')),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    }
                    final topic = topics[i];
                    return ListTile(
                      title: Text(topic.name),
                      leading: Icon(
                        topic.isClosed ? Icons.lock_outline : Icons.tag,
                      ),
                      enabled: !topic.isClosed,
                      onTap: () => Navigator.of(context).pop(topic),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
