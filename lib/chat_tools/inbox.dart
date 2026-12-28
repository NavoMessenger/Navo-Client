part of 'tools_ui.dart';

class ToolsInbox extends StatelessWidget {
  const ToolsInbox({super.key, required this.inbox});
  final Widget inbox;
  @override
  Widget build(BuildContext context) {
    if (!ToolFlags.radar && !ToolFlags.memory) return inbox;
    return DefaultTabController(
      length: 1 + (ToolFlags.memory ? 1 : 0) + (ToolFlags.radar ? 1 : 0),
      child: Column(
        children: [
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: AppStrings.t('readLaterAction')),
              if (ToolFlags.memory) Tab(text: tr('Pending')),
              if (ToolFlags.radar) Tab(text: tr('Following')),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                inbox,
                if (ToolFlags.memory) const _Notes(),
                if (ToolFlags.radar) const _Radar(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Notes extends StatefulWidget {
  const _Notes({this.chat, this.topic});
  final int? chat, topic;
  @override
  State<_Notes> createState() => _NotesState();
}

class _NotesState extends State<_Notes> with AutomaticKeepAliveClientMixin {
  int filter = 0;
  String query = '';
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: tools,
      builder: (ctx, _) {
        final entries = tools.notes.values
            .where(
              (n) =>
                  widget.chat == null ||
                  (n['chat'] == widget.chat &&
                      (widget.topic == null || n['topic'] == widget.topic)),
            )
            .toList();
        int status(Json n) => n['archived'] == true
            ? 2
            : n['done'] == true
            ? 1
            : 0;
        final counts = [0, 0, 0];
        final visible = <Json>[];
        for (final n in entries) {
          if (query.isNotEmpty &&
              !'${n["title"]} ${n["note"] ?? ""}'.toLowerCase().contains(
                query,
              )) {
            continue;
          }
          counts[status(n)]++;
          if (status(n) == filter) visible.add(n);
        }
        visible.sort((a, b) {
          final cmp = ((a['due'] ?? 9007199254740991) as int).compareTo(
            b['due'] ?? 9007199254740991,
          );
          return cmp != 0 ? cmp : (b['date'] as int).compareTo(a['date']);
        });
        final today = DateUtils.dateOnly(DateTime.now()).millisecondsSinceEpoch;
        final inset = widget.chat == null ? 16.0 : 0.0;
        final tabs = [
          tr('Pending'),
          AppStrings.t('checklistMarkDone'),
          AppStrings.t('chatFoldersExcludeArchived'),
        ];
        return ListView.builder(
          primary: false,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            inset,
            6,
            inset,
            24 + MediaQuery.paddingOf(ctx).bottom,
          ),
          itemCount: 1 + (visible.isEmpty ? 1 : visible.length),
          itemBuilder: (ctx, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entries.length >= 6 || query.isNotEmpty)
                    NavoSearchField(
                      placeholder: AppStrings.t('composerPickerSearch'),
                      onChanged: (v) =>
                          setState(() => query = v.trim().toLowerCase()),
                      onClear: () => setState(() => query = ''),
                    ),
                  if (entries.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final (j, t) in tabs.indexed)
                          choice(
                            '$t · ${counts[j]}',
                            filter == j,
                            () => setState(() => filter = j),
                          ),
                      ],
                    ),
                ],
              );
            }
            if (visible.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 38,
                  horizontal: 12,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.bookmark_border_rounded,
                      color: ctx.colors.textTertiary,
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    Text(tr('Empty')),
                    if (entries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: hint(ctx, tr('PendingHint')),
                      ),
                  ],
                ),
              );
            }
            final n = visible[i - 1], done = n['done'] == true;
            final due = n['due'] as int?;
            final overdue = due != null && due < today && filter == 0;
            return ListTile(
              key: ValueKey(sourceKey(n['chat'], n['id'])),
              contentPadding: EdgeInsets.zero,
              minLeadingWidth: 0,
              horizontalTitleGap: 6,
              leading: Checkbox(
                value: done,
                onChanged: (v) {
                  n['done'] = v;
                  if (v == true) n.remove('pinned');
                  tools.save();
                },
              ),
              title: Text(
                n['note'] ?? tr('Lost'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
              subtitle: Text(
                [
                  if (due != null)
                    due == today
                        ? tr('Today')
                        : due ==
                              DateUtils.addDaysToDate(
                                DateTime.now(),
                                1,
                              ).millisecondsSinceEpoch
                        ? tr('Tomorrow')
                        : DateFormat.Md().format(
                            DateTime.fromMillisecondsSinceEpoch(due),
                          ),
                  tr(NoteKind.values[n['kind']].name),
                  n['title'],
                  if (n['lost'] == true) tr('Lost'),
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: overdue
                      ? Theme.of(ctx).colorScheme.error
                      : ctx.colors.textSecondary,
                ),
              ),
              onTap: () => editNote(ctx, n),
              trailing: PopupMenuButton<String>(
                onSelected: (v) {
                  if (!ctx.mounted ||
                      !identical(
                        n,
                        tools.notes[sourceKey(n['chat'], n['id'])],
                      )) {
                    return;
                  }
                  if (v == 'archive') {
                    n['archived'] = n['archived'] != true;
                    n.remove('pinned');
                    tools.save();
                  }
                  if (v == 'source') goSource(ctx, n);
                },
                itemBuilder: (_) => [
                  if (n['lost'] != true)
                    PopupMenuItem(value: 'source', child: Text(tr('Source'))),
                  PopupMenuItem(
                    value: 'archive',
                    child: Text(
                      tr(n['archived'] == true ? 'Restore' : 'Archive'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

Future<void> showNotes(BuildContext c, int chat, {int? topic}) => panel<void>(
  c,
  tr('Pending'),
  (ctx, _) => [
    SizedBox(
      height: MediaQuery.sizeOf(ctx).height * .55,
      child: _Notes(chat: chat, topic: topic),
    ),
  ],
);

class _Radar extends StatefulWidget {
  const _Radar();
  @override
  State<_Radar> createState() => _RadarState();
}

Future<void> _manageRules(BuildContext context) {
  String query = '';
  return panel<void>(context, tr('Rules'), (ctx, set) {
    final rules = tools.rules.entries
        .where(
          (item) => '${item.value["word"]} ${item.value["title"]}'
              .toLowerCase()
              .contains(query),
        )
        .toList();
    return [
      if (tools.rules.length >= 6 || query.isNotEmpty)
        NavoSearchField(
          placeholder: AppStrings.t('composerPickerSearch'),
          onChanged: (v) => set(() => query = v.trim().toLowerCase()),
          onClear: () => set(() => query = ''),
        ),
      if (rules.isEmpty)
        Text(tr('Empty'))
      else
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .55,
          ),
          child: ListView.builder(
            primary: false,
            shrinkWrap: true,
            itemCount: rules.length,
            itemBuilder: (_, i) {
              final entry = rules[i], r = entry.value;
              return action(
                r['word'],
                () => watchTopic(ctx, r['chat'], r['title'], id: entry.key),
                sub: [
                  r['title'],
                  if (r['cap'] != null) '< ¥${r["cap"]}',
                ].join(' · '),
                trailing: Switch(
                  value: r['paused'] != true,
                  onChanged: (v) {
                    r['paused'] = !v;
                    tools.save();
                    if (v) tools.refresh();
                  },
                ),
              );
            },
          ),
        ),
    ];
  });
}

class _RadarState extends State<_Radar> with AutomaticKeepAliveClientMixin {
  final selected = <String>{};
  bool busy = false;
  int version = tools.epoch;
  @override
  bool get wantKeepAlive => true;

  Future<void> _summarize(List<Json> chosen) async {
    setState(() => busy = true);
    final reply = await enhance(
      context,
      'Summarize the selected items concisely, cite each input id in brackets. Do not infer missing facts.',
      chosen,
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (reply == null) return;
    await panel<void>(
      context,
      tr('AI'),
      (inner, _) => [
        SelectableText(reply),
        for (final (i, r) in chosen.indexed)
          action(
            '[${i + 1}] ${r["title"]}',
            () => goSource(inner, r),
            sub: r['text'],
          ),
      ],
    );
  }

  Widget _bookmark(BuildContext ctx, Json r) => IconButton(
    tooltip: AppStrings.t('readLaterAction'),
    icon: const AppIcon(HeroAppIcons.clock),
    onPressed: () async {
      final epoch = tools.epoch, client = TdClient.shared.requestClientId;
      if (!await validate(r, client) || !tools.current(epoch, client)) {
        if (ctx.mounted) showToast(ctx, tr('Lost'));
        return;
      }
      final ok = await ReadLaterStore.shared.add(
        ReadLaterItem(
          chatId: r['chat'],
          messageId: r['id'],
          chatTitle: r['title'],
          preview: r['text'],
          date: r['date'],
          addedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (ctx.mounted) {
        showToast(ctx, ok ? 'readLaterAdded' : 'readLaterAlreadyAdded');
      }
    },
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: tools,
      builder: (ctx, _) {
        if (version != tools.epoch) {
          selected.clear();
          version = tools.epoch;
        }
        final groups = <String, Map<String, Json>>{};
        final sorted = tools.hits.values.toList()
          ..sort((a, b) => (b['date'] as int).compareTo(a['date']));
        for (final r in sorted) {
          final String key = r['origin'] ?? groupKey(r['text']);
          (groups[key] ??= {})[sourceKey(r['chat'], r['id'])] = r;
        }
        final results = groups.values.toList();
        selected.removeWhere((key) => !results.any((g) => g.containsKey(key)));
        final chosen = [
          for (final g in results)
            for (final k in g.keys)
              if (selected.contains(k)) g[k]!,
        ];
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  if (chosen.isNotEmpty) ...[
                    IconButton(
                      tooltip: MaterialLocalizations.of(ctx).cancelButtonLabel,
                      onPressed: busy ? null : () => setState(selected.clear),
                      icon: const Icon(Icons.close),
                    ),
                    Expanded(
                      child: NavoGlassButton(
                        prominent: true,
                        onPressed: busy ? null : () => _summarize(chosen),
                        child: Text('${tr("AI")} · ${chosen.length}'),
                      ),
                    ),
                  ] else ...[
                    Flexible(
                      child: TextButton.icon(
                        onPressed: () => chooseSources(ctx),
                        icon: const Icon(Icons.add),
                        label: Text(
                          tr('Watch'),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (tools.rules.isNotEmpty) ...[
                      Flexible(
                        child: TextButton(
                          onPressed: () => _manageRules(ctx),
                          child: Text(
                            '${tr("Rules")} · ${tools.rules.length}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: AppStrings.t('resourceMetricsRefresh'),
                        onPressed: tools.refreshing ? null : tools.refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ],
                ],
              ),
            ),
            if (busy || tools.refreshing) const LinearProgressIndicator(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: tools.refresh,
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    24 + MediaQuery.paddingOf(ctx).bottom,
                  ),
                  itemCount: results.length + 1,
                  itemBuilder: (ctx, i) {
                    if (i == 0) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (tools.checked > 0)
                            hint(
                              ctx,
                              '${tr("Local")} · ${fmt(tools.checked ~/ 1000)}',
                            ),
                          if (results.isEmpty) ...[
                            const SizedBox(height: 24),
                            Center(child: Text(tr('Empty'))),
                            const SizedBox(height: 8),
                            hint(ctx, tr('RadarHint')),
                          ],
                        ],
                      );
                    }
                    final group = results[i - 1];
                    final first = group.values.first;
                    final leading = Checkbox(
                      value: group.keys.any(selected.contains),
                      onChanged: busy
                          ? null
                          : (v) => setState(() {
                              selected.removeAll(group.keys);
                              if (v == true) selected.add(group.keys.first);
                            }),
                    );
                    final title = Text(
                      first['text'],
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    );
                    final sub = Text(
                      [
                        if (group.length > 1) '×${group.length}',
                        fmt(first['date']),
                        first['title'],
                      ].join(' · '),
                      maxLines: 2,
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: ctx.colors.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    );
                    if (group.length == 1) {
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        horizontalTitleGap: 6,
                        leading: leading,
                        title: title,
                        subtitle: sub,
                        trailing: _bookmark(ctx, first),
                        onTap: () => goSource(ctx, first),
                      );
                    }
                    return ExpansionTile(
                      key: PageStorageKey(group.keys.first),
                      tilePadding: EdgeInsets.zero,
                      leading: leading,
                      title: title,
                      subtitle: sub,
                      children: [
                        for (final r in group.values)
                          action(
                            r['title'],
                            () => goSource(ctx, r),
                            sub: r['text'],
                            trailing: _bookmark(ctx, r),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<void> chooseSources(BuildContext c) async {
  final td = TdClient.shared,
      client = td.requestClientId,
      version = tools.epoch;
  final raw = td.latestChatFoldersUpdate;
  final folders =
      raw?.objects('chat_folders') ??
      raw?.objects('chat_folder_infos') ??
      <Json>[];
  final folder = folders.isEmpty
      ? 0
      : await panel<int>(
          c,
          tr('Watch'),
          (ctx, _) => [
            action(
              AppStrings.t('chatPickerChooseChat'),
              () => Navigator.pop(ctx, 0),
            ),
            for (final f in folders)
              action(
                f.obj('name')?.obj('text')?.str('text') ??
                    f.str('title') ??
                    AppStrings.t('chatInfoChatFolders'),
                () => Navigator.pop(
                  ctx,
                  f.integer('id') ?? f.integer('chat_folder_id'),
                ),
              ),
          ],
        );
  if (!c.mounted || folder == null || !tools.current(version, client)) return;
  try {
    final initial = <int>{};
    if (folder != 0) {
      final list = {'@type': 'chatListFolder', 'chat_folder_id': folder};
      try {
        await td.queryTo({
          '@type': 'loadChats',
          'chat_list': list,
          'limit': 100,
        }, client);
      } on TdError catch (e) {
        if (e.code != 404) rethrow;
      }
      final raw = await td.queryTo({
        '@type': 'getChats',
        'chat_list': list,
        'limit': 100,
      }, client);
      for (final id in raw.int64Array('chat_ids') ?? <int>[]) {
        if (!tools.current(version, client)) return;
        if (id < 0) {
          final data = await td.queryTo({
            '@type': 'getChat',
            'chat_id': id,
          }, client);
          if ({
                ChatKind.group,
                ChatKind.channel,
              }.contains(TDParse.chatKind(data)) &&
              data['has_protected_content'] != true) {
            initial.add(id);
          }
        }
      }
    }
    if (!c.mounted || !tools.current(version, client)) return;
    final ids = await NavoRouter.pushPage<Set<int>>(
      c,
      ChatPickerView(
        title: tr('Watch'),
        initiallySelected: initial,
        maxSelection: 100,
        chatFilter: (chat) =>
            chat.kind == ChatKind.group || chat.kind == ChatKind.channel,
      ),
    );
    if (ids == null || ids.isEmpty) return;
    final chats = <int, String>{};
    for (final id in ids) {
      if (!tools.current(version, client)) return;
      final data = await td.queryTo({
        '@type': 'getChat',
        'chat_id': id,
      }, client);
      if ({ChatKind.group, ChatKind.channel}.contains(TDParse.chatKind(data)) &&
          data['has_protected_content'] != true) {
        chats[id] = data.str('title') ?? '';
      }
    }
    if (!c.mounted || !tools.current(version, client)) return;
    if (chats.isEmpty) {
      showToast(c, tr('Lost'));
      return;
    }
    await watchTopic(c, chats.keys.first, chats.values.first, sources: chats);
  } catch (_) {
    if (c.mounted) showToast(c, tr('Failed'));
  }
}
