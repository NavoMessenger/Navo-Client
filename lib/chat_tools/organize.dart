part of 'tools_ui.dart';

typedef DraftPoll =
    Future<bool> Function(String, List<String>, Future<bool> Function());

List<String> pollChoices(Iterable<String> lines) {
  final options = <String>{};
  for (final line in lines) {
    final parts = line.split(RegExp(r'[\n、;；]'));
    for (final p in parts) {
      final s = p.trim().replaceFirst(RegExp(r'^(?:[-•]|\d+[.)、])\s*'), '');
      if (s.isEmpty ||
          RegExp(
            r'^(我都行|都可以|都行|随便|either|any time|ok)[!！。.]?$',
            caseSensitive: false,
          ).hasMatch(s)) {
        continue;
      }
      options.add(clip(s, 100));
      if (options.length >= 10) return options.toList();
    }
  }
  return options.take(10).toList();
}

Future<void> organize(
  BuildContext c,
  List<ChatMessage> messages,
  int chat,
  String title,
  int? topic, {
  required bool Function() current,
  required void Function(int) jump,
  DraftPoll? poll,
  bool remember = false,
}) async {
  final epoch = tools.epoch, client = TdClient.shared.requestClientId;
  bool active() => c.mounted && current() && tools.current(epoch, client);
  final rows = <Json>[];
  final candidates = messages
      .where(eligible)
      .where((m) => bodyOf(m).isNotEmpty)
      .take(100)
      .toList();
  for (int offset = 0; offset < candidates.length; offset += 8) {
    if (!active()) return;
    final batch = await Future.wait(
      candidates.skip(offset).take(8).map((m) async {
        final row = source(m, chat, title, topic);
        if (m.chatId != null && m.chatId != chat) return null;
        if (!await allowedSource(row, client)) return null;
        return {
          ...row,
          if (row['excerpt'] == true) 'full': bodyOf(m),
          'author': chat > 0 ? '' : m.senderName ?? '',
        };
      }),
    );
    rows.addAll(batch.whereType<Json>());
  }
  if (!c.mounted || !active()) return;
  if (rows.isEmpty) {
    showToast(c, tr('Lost'));
    return;
  }
  if (remember) {
    await editNote(c, rows.single);
    return;
  }
  Future<bool> verified() => validateRows(rows, client, active);

  await showOrganizedRows(
    c,
    rows,
    active: active,
    verified: verified,
    jump: jump,
    poll: poll,
    skipped: messages.length - rows.length,
  );
}

Future<void> showOrganizedRows(
  BuildContext c,
  List<Json> rows, {
  required bool Function() active,
  required Future<bool> Function() verified,
  required void Function(int) jump,
  DraftPoll? poll,
  int skipped = 0,
}) async {
  Recipe recipe = const Recipe('', LayoutKind.list);
  final done = <int>{};
  final edits = <int, String>{};
  String original(Json r) => r['full'] ?? r['text'];
  String local(Json r) => edits[r['id']] ?? original(r);
  final ordered = rows.toList()
    ..sort((a, b) => (a['date'] as int).compareTo(b['date']));
  bool busy = false;
  Map<int, String> adjusted = {};

  await panel<void>(c, tr('Organize'), (ctx, set) {
    final list = ordered
        .where(
          (r) =>
              original(r).toLowerCase().contains(recipe.filter.toLowerCase()),
        )
        .toList();
    final layout = recipe.layout;
    String column(Json r) =>
        recipe.author && (r['author'] as String?)?.isNotEmpty == true
        ? r['author']
        : fmt(r['date']);
    final items = <({Json row, String text})>[];
    for (final r in recipe.reverse ? list.reversed : list) {
      final text = adjusted[r['id']] ?? local(r);
      if (adjusted.isNotEmpty && !adjusted.containsKey(r['id'])) continue;
      if (layout == LayoutKind.links) {
        for (final match in linkPattern.allMatches(text)) {
          items.add((row: r, text: match[0]!));
        }
      } else {
        items.add((row: r, text: text));
      }
    }
    final options = layout == LayoutKind.poll || poll != null
        ? pollChoices(items.map((e) => e.text))
        : const <String>[];
    final amounts = layout == LayoutKind.table
        ? items.map((e) => quantities(local(e.row))).toList()
        : <({int? count, int? cents})>[];
    final people = amounts.map((a) => a.count).whereType<int>().toList();
    final money = amounts.map((a) => a.cents).whereType<int>().toList();
    final totals = [
      if (people.isNotEmpty)
        '${tr("Count")} · ${people.reduce((a, b) => a + b)}',
      if (money.isNotEmpty)
        '${tr("Total")} · ¥${(money.reduce((a, b) => a + b) / 100).toStringAsFixed(2)}',
      if (amounts.any((a) => a.count == null && a.cents == null))
        '${tr("Unknown")} · ${amounts.where((a) => a.count == null && a.cents == null).length}',
    ].join('   ');

    void select(Recipe r) {
      set(() {
        recipe = r;
        adjusted = {};
      });
    }

    String output() => layout == LayoutKind.poll
        ? options.join('\n')
        : items
              .map((e) {
                final prefix = switch (layout) {
                  LayoutKind.time => fmt(e.row['date']),
                  LayoutKind.list => done.contains(e.row['id']) ? '☑' : '☐',
                  LayoutKind.table => column(e.row),
                  _ => '',
                };
                return '$prefix ${e.text}'.trim();
              })
              .join('\n');
    Future<void> draft() async {
      set(() => busy = true);
      if (await verified() && ctx.mounted && active()) {
        bool sent;
        try {
          sent = await poll!(tr('Question'), options, verified);
        } catch (_) {
          if (ctx.mounted) {
            set(() => busy = false);
            showToast(ctx, tr('Failed'));
          }
          return;
        }
        if (sent && ctx.mounted) {
          Navigator.pop(ctx);
          return;
        }
      } else if (ctx.mounted) {
        showToast(ctx, tr('Lost'));
      }
      if (ctx.mounted) set(() => busy = false);
    }

    Future<void> ai(bool notes) async {
      set(() => busy = true);
      final result = <int, String>{};
      final answer = await enhance(
        ctx,
        notes
            ? 'Extract commitments, preferences and dates. Preserve speaker, ambiguous dates and uncertainty. Return JSON array of {"id":input id,"text":"concise note"}.'
            : 'Organize into ${layout.name}. Deduplicate and condense each item. Preserve counts and uncertainty. Return JSON array only, each item {"id":input id,"text":"value"}.',
        list,
        accepts: (raw) {
          for (final record in jsonDecode(raw) as List) {
            final i = (record['id'] as int) - 1;
            final text = (record['text'] as String).trim();
            if (i < 0 ||
                i >= list.length ||
                text.isEmpty ||
                text.length > 600 ||
                result.containsKey(list[i]['id'])) {
              return false;
            }
            result[list[i]['id']] = text;
          }
          return result.isNotEmpty;
        },
      );
      if (!ctx.mounted) return;
      set(() => busy = false);
      if (answer == null || !active()) return;
      try {
        if (notes) {
          await panel<void>(
            ctx,
            tr('Remember'),
            (inner, _) => [
              for (final row in list)
                if (result.containsKey(row['id']))
                  action(
                    result[row['id']]!,
                    () => editNote(inner, row, suggestion: result[row['id']]),
                    sub: row['text'],
                  ),
            ],
          );
        } else {
          set(() => adjusted = result);
        }
      } catch (_) {
        if (ctx.mounted) showToast(ctx, tr('Failed'));
      }
    }

    return [
      hint(
        ctx,
        '${list.length == rows.length ? rows.length : "${list.length} / ${rows.length}"} · ${adjusted.isEmpty ? tr("Local") : tr("AI")}${skipped > 0 ? " · ${tr("Skipped")} $skipped" : ""}',
      ),
      if (adjusted.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.undo),
            onPressed: busy ? null : () => set(() => adjusted = {}),
            label: Text(tr('Local')),
          ),
        ),
      if (busy) const LinearProgressIndicator(),
      Wrap(
        spacing: 2,
        children: [
          for (final l in LayoutKind.values)
            choice(
              label(l),
              layout == l,
              busy
                  ? null
                  : () {
                      if (layout != l || recipe.name.isNotEmpty) {
                        select(Recipe('', l, author: l == LayoutKind.table));
                      }
                    },
            ),
        ],
      ),
      if (recipe.name.isNotEmpty)
        Text('${recipe.name} ${recipe.ai ? tr("AI") : ""}'),
      if (totals.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: ctx.colors.action.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            totals,
            style: Theme.of(
              ctx,
            ).textTheme.labelLarge?.copyWith(color: ctx.colors.action),
          ),
        ),
      if (layout == LayoutKind.poll ? options.isEmpty : items.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Center(child: Text(tr('Empty'))),
        ),
      if (layout == LayoutKind.poll) ...[
        hint(ctx, tr('PollLimit')),
        for (final (i, o) in options.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('${i + 1}. $o'),
          ),
      ],
      if (layout != LayoutKind.poll && items.isNotEmpty)
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .31,
          ),
          child: ListView.builder(
            key: ValueKey(recipe),
            primary: false,
            shrinkWrap: true,
            itemCount: items.length,
            itemBuilder: (_, i) {
              final item = items[i], row = item.row;
              final int id = row['id'];
              final line = layout == LayoutKind.table
                  ? Row(
                      children: [
                        SizedBox(
                          width: 84,
                          child: Text(
                            column(row),
                            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                              color: ctx.colors.textSecondary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            item.text,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    )
                  : Text(
                      item.text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    );
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: layout == LayoutKind.list
                    ? Checkbox(
                        value: done.contains(id),
                        onChanged: busy
                            ? null
                            : (v) => set(() {
                                if (v == true) {
                                  done.add(id);
                                } else {
                                  done.remove(id);
                                }
                              }),
                      )
                    : null,
                title: line,
                subtitle: layout == LayoutKind.time
                    ? Text(fmt(row['date']))
                    : null,
                onTap: busy
                    ? null
                    : () => panel<void>(
                        ctx,
                        fmt(row['date']),
                        (inner, _) => [
                          SelectableText(item.text),
                          if (adjusted.isEmpty && layout != LayoutKind.links)
                            action(AppStrings.t('messageActionEdit'), () async {
                              var value = item.text;
                              final changed = await panel<String>(
                                inner,
                                AppStrings.t('messageActionEdit'),
                                (editor, refresh) => [
                                  TextFormField(
                                    initialValue: value,
                                    minLines: 2,
                                    maxLines: 6,
                                    autofocus: true,
                                    onChanged: (v) => refresh(() => value = v),
                                  ),
                                  hint(editor, tr('LocalEdit')),
                                  saveButton(
                                    value.trim().isEmpty
                                        ? null
                                        : () => Navigator.pop(
                                            editor,
                                            value.trim(),
                                          ),
                                  ),
                                ],
                              );
                              if (changed == null ||
                                  !inner.mounted ||
                                  !ctx.mounted ||
                                  !active()) {
                                return;
                              }
                              set(() => edits[id] = changed);
                              Navigator.pop(inner);
                            }, leading: const Icon(Icons.edit_outlined)),

                          if (ToolFlags.memory)
                            action(
                              tr('Remember'),
                              () => editNote(
                                inner,
                                row,
                                suggestion:
                                    adjusted[id] ??
                                    (edits[id] == null
                                        ? null
                                        : clip(edits[id]!, 600)),
                              ),
                            ),
                          action(tr('Source'), () async {
                            if (!await verified() || !active()) {
                              if (inner.mounted) showToast(inner, tr('Lost'));
                              return;
                            }
                            if (!inner.mounted || !ctx.mounted) return;
                            Navigator.pop(inner);
                            Navigator.pop(ctx);
                            if (active()) jump(id);
                          }),
                        ],
                      ),
              );
            },
          ),
        ),
      const Divider(),
      if (poll != null && layout == LayoutKind.poll)
        NavoGlassButton(
          prominent: true,
          onPressed: busy || options.isEmpty ? null : draft,
          child: Text(tr('Draft')),
        ),
      Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          NavoGlassButton(
            icon: const Icon(Icons.copy_outlined, size: 18),
            onPressed:
                busy ||
                    (layout == LayoutKind.poll
                        ? options.isEmpty
                        : items.isEmpty)
                ? null
                : () async {
                    final text = [
                      if (totals.isNotEmpty) totals,
                      output(),
                    ].join('\n');
                    if (layout == LayoutKind.table &&
                        recipe.author &&
                        list.any(
                          (r) => (r['author'] as String?)?.isNotEmpty == true,
                        )) {
                      if (!await confirmDialog(
                            ctx,
                            title: 'messageActionCopy',
                            message: text,
                            confirmText: 'messageActionCopy',
                          ) ||
                          !ctx.mounted) {
                        return;
                      }
                    }
                    set(() => busy = true);
                    try {
                      if (!await verified() || !active()) {
                        if (ctx.mounted) showToast(ctx, tr('Lost'));
                        return;
                      }
                      if (!ctx.mounted) return;
                      await Clipboard.setData(ClipboardData(text: text));
                      if (ctx.mounted) showToast(ctx, 'mediaClipboardCopied');
                    } catch (_) {
                      if (ctx.mounted) showToast(ctx, tr('Failed'));
                    } finally {
                      if (ctx.mounted) set(() => busy = false);
                    }
                  },
            label: AppStrings.t('messageActionCopy'),
          ),
          if (ToolFlags.skills)
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      final r = await skills(ctx, recipe);
                      if (ctx.mounted && r != null) select(r);
                    },
              child: Text(tr('Skills')),
            ),
          if (recipe.ai)
            TextButton(
              onPressed: busy || list.isEmpty ? null : () => ai(false),
              child: Text(tr('AI')),
            ),
          if (!recipe.ai || ToolFlags.memory)
            PopupMenuButton<bool>(
              enabled: !busy && list.isNotEmpty,
              tooltip: tr('AI'),
              icon: const Icon(Icons.auto_awesome_outlined),
              onSelected: ai,
              itemBuilder: (_) => [
                if (!recipe.ai)
                  PopupMenuItem(value: false, child: Text(tr('AI'))),
                if (ToolFlags.memory)
                  PopupMenuItem(
                    value: true,
                    child: Text('AI · ${tr("Remember")}'),
                  ),
              ],
            ),
          if (poll != null && layout != LayoutKind.poll && options.length >= 2)
            TextButton(
              onPressed: busy ? null : draft,
              child: Text(tr('Draft')),
            ),
        ],
      ),
    ];
  });
}

String describeRecipe(Recipe r) => [
  label(r.layout),
  if (r.filter.isNotEmpty) '${tr("Keyword")} · ${r.filter}',
  if (r.author && r.layout == LayoutKind.table) tr('Author'),
  if (r.reverse) tr('Reverse'),
  if (r.ai) tr('AI'),
].join(' · ');

Future<Recipe?> skills(BuildContext c, Recipe current) {
  final epoch = tools.epoch;
  return panel<Recipe>(c, tr('Skills'), (ctx, set) {
    Future<void> editor(
      Recipe value, {
      bool imported = false,
      bool editing = false,
    }) async {
      String name = value.name, filter = value.filter;
      var layout = value.layout,
          reverse = value.reverse,
          author = value.author,
          ai = value.ai;
      final saved = await panel<Recipe>(
        ctx,
        imported ? tr('Import') : tr('SaveSkill'),
        (inner, update) => [
          TextFormField(
            initialValue: name,
            maxLength: 48,
            decoration: InputDecoration(labelText: tr('Name')),
            onChanged: (v) => update(() => name = v),
          ),
          TextFormField(
            initialValue: filter,
            maxLength: 48,
            decoration: InputDecoration(labelText: tr('Keyword')),
            onChanged: (v) => filter = v,
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final l in LayoutKind.values)
                choice(label(l), layout == l, () => update(() => layout = l)),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Reverse')),
            value: reverse,
            onChanged: (v) => update(() => reverse = v),
          ),
          if (layout == LayoutKind.table)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Author')),
              value: author,
              onChanged: (v) => update(() => author = v),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('AI')),
            subtitle: Text(tr('Cost')),
            value: ai,
            onChanged: (v) => update(() => ai = v),
          ),
          saveButton(
            name.trim().isEmpty
                ? null
                : () async {
                    try {
                      final r = Recipe.parse(
                        jsonEncode(
                          Recipe(
                            name,
                            layout,
                            filter: filter,
                            author: layout == LayoutKind.table && author,
                            reverse: reverse,
                            ai: ai,
                          ),
                        ),
                      );
                      if ((!editing || value.name != r.name) &&
                          tools.recipes.containsKey(r.name) &&
                          !await confirmDialog(
                            inner,
                            title: 'messageActionEdit',
                            message: r.name,
                          )) {
                        return;
                      }
                      if (!inner.mounted || epoch != tools.epoch) return;
                      if (editing && value.name != r.name) {
                        tools.recipes.remove(value.name);
                      }
                      tools.recipes[r.name] = r.toJson();
                      tools.save();
                      Navigator.pop(inner, r);
                    } catch (_) {
                      if (inner.mounted) showToast(inner, tr('Failed'));
                    }
                  },
            label: tr('Apply'),
          ),
        ],
      );
      if (saved != null && ctx.mounted && epoch == tools.epoch) {
        Navigator.pop(ctx, saved);
      }
    }

    Future<void> share(Recipe r) async {
      final raw = jsonEncode(r);
      if (!await confirmDialog(
            ctx,
            title: tr('Share'),
            message: [
              tr('TemplateOnly'),
              r.name,
              describeRecipe(r),
              r.ai ? tr('Cost') : tr('Local'),
            ].join('\n'),
          ) ||
          !ctx.mounted ||
          epoch != tools.epoch) {
        return;
      }
      try {
        final bytes = Uint8List.fromList(utf8.encode(raw));
        final box = ctx.findRenderObject() as RenderBox;
        if (Platform.isWindows || Platform.isLinux) {
          final path = await FilePicker.platform.saveFile(
            fileName: 'navo.skill.json',
          );
          if (path != null) await File(path).writeAsBytes(bytes);
        } else {
          await SharePlus.instance.share(
            ShareParams(
              files: [XFile.fromData(bytes, mimeType: 'application/json')],
              fileNameOverrides: ['navo.skill.json'],
              text: '${r.name} · ${describeRecipe(r)}',
              sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
            ),
          );
        }
      } catch (_) {
        if (ctx.mounted) showToast(ctx, tr('Failed'));
      }
    }

    Widget tile(Recipe r, {bool custom = false}) => action(
      r.name,
      () => Navigator.pop(ctx, r),
      sub: describeRecipe(r) == r.name ? null : describeRecipe(r),
      leading: Icon(
        custom ? Icons.bookmark_border : Icons.grid_view_rounded,
        color: ctx.colors.action,
      ),
      trailing: PopupMenuButton<String>(
        onSelected: (v) async {
          if (epoch != tools.epoch || !ctx.mounted) return;
          if (v == 'edit') return editor(r, editing: custom);
          if (v == 'share') return share(r);
          if (v == 'delete' &&
              custom &&
              await confirmDialog(
                ctx,
                title: 'chatDelete',
                message: r.name,
                destructive: true,
              ) &&
              ctx.mounted &&
              epoch == tools.epoch) {
            tools.recipes.remove(r.name);
            tools.save();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'edit',
            child: Text(AppStrings.t('messageActionEdit')),
          ),
          PopupMenuItem(value: 'share', child: Text(tr('Share'))),
          if (custom)
            PopupMenuItem(
              value: 'delete',
              child: Text(AppStrings.t('chatDelete')),
            ),
        ],
      ),
    );
    return [
      NavoGlassButton(
        onPressed: () => editor(current),
        icon: const Icon(Icons.add),
        label: tr('SaveSkill'),
      ),
      for (final data in tools.recipes.values)
        tile(Recipe.parse(jsonEncode(data)), custom: true),
      const SizedBox(height: 12),
      hint(ctx, tr('Presets')),
      tile(Recipe(tr('Signup'), LayoutKind.table, author: true)),
      tile(Recipe(label(LayoutKind.links), LayoutKind.links)),
      tile(Recipe(label(LayoutKind.poll), LayoutKind.poll)),
      const Divider(),
      action(
        tr('Import'),
        leading: const Icon(Icons.file_open_outlined),
        () async {
          try {
            final file = (await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['json'],
            ))?.files.single;
            if (file == null) return;
            if (file.size > 4096 || file.path == null) {
              throw const FormatException();
            }
            final raw = await File(
              file.path!,
            ).openRead(0, 4097).transform(utf8.decoder).join();
            final parsed = Recipe.parse(raw);
            if (ctx.mounted && epoch == tools.epoch) {
              await editor(parsed, imported: true);
            }
          } catch (_) {
            if (ctx.mounted) showToast(ctx, tr('Failed'));
          }
        },
      ),
      action(
        'AI · ${tr("SaveSkill")}',
        leading: const Icon(Icons.auto_awesome_outlined),
        () async {
          var text = '';
          final instruction = await panel<String>(
            ctx,
            tr('SaveSkill'),
            (inner, _) => [
              TextField(maxLength: 250, onChanged: (v) => text = v),
              TextButton(
                onPressed: () => Navigator.pop(inner, text),
                child: Text(tr('AI')),
              ),
            ],
          );
          if (!ctx.mounted ||
              instruction == null ||
              instruction.trim().isEmpty) {
            return;
          }
          final result = await enhance(
            ctx,
            'Convert request into a JSON template only: {"v":1,"name":"short label","layout":"list|table|time|poll|links","filter":"literal substring or empty","reverse":false,"author":false,"ai":false}. Choose one layout.',
            [],
            instruction: instruction,
            accepts: (answer) {
              Recipe.parse(answer);
              return true;
            },
          );
          if (ctx.mounted && result != null) {
            try {
              await editor(Recipe.parse(result));
            } catch (_) {
              if (ctx.mounted) showToast(ctx, tr('Failed'));
            }
          }
        },
      ),
    ];
  });
}

Future<void> importSkill(BuildContext c, String path) async {
  final token = tools.epoch;
  try {
    final file = File(path);
    if (await file.length() > 4096) throw const FormatException();
    final recipe = Recipe.parse(
      await file.openRead(0, 4097).transform(utf8.decoder).join(),
    );
    if (!c.mounted || token != tools.epoch) return;
    final title = tools.recipes.containsKey(recipe.name)
        ? 'messageActionEdit'
        : 'toolImport';
    final preview = [
      recipe.name,
      label(recipe.layout),
      if (recipe.filter.isNotEmpty) '${tr("Keyword")} · ${recipe.filter}',
      if (recipe.author) tr('Author'),
      if (recipe.reverse) tr('Reverse'),
      recipe.ai ? tr('Cost') : tr('Local'),
    ].join('\n');
    if (await confirmDialog(
          c,
          title: title,
          message: preview,
          confirmText: 'chatAdminsSave',
        ) &&
        token == tools.epoch &&
        c.mounted) {
      tools.recipes[recipe.name] = recipe.toJson();
      tools.save();
      showToast(c, tr('Skills'));
    }
  } catch (_) {
    if (c.mounted) showToast(c, tr('Failed'));
  }
}
