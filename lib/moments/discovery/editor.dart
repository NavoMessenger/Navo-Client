import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/app_localizations.dart';
import '../../platform/export_local_file.dart';
import '../../plus/plus_view.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_models.dart';
import 'discovery.dart';
import 'events.dart';
import 'rule.dart';

Future<void> editDiscovery(
  BuildContext context, {
  required bool series,
  DiscoveryRule? rule,
  int? chat,
  ChatMessage? message,
  String? selection,
}) async {
  final session = Discovery.shared.current;
  if (session == null) return;
  String text = selection ?? (message == null ? '' : discoveryText(message));
  if (chat != null && message != null) {
    try {
      if (await session.verify(chat) == null) return;
      final raw = await session.query({
        '@type': 'getMessage',
        'chat_id': chat,
        'message_id': message.id,
      });
      final sample = session.sample(chat, raw);
      if (sample == null) return;
      if (selection == null) text = sample.text;
    } catch (_) {
      return;
    }
  }
  if (!context.mounted || !session.valid) return;
  final now = discoveryNow();
  final initial =
      rule ??
      DiscoveryRule(
        id: '${series ? 'series' : 'rule'}:${discoveryId()}',
        title: candidateTitle(text, series),
        sources: !series || chat == null ? {} : {chat},
        created: now,
      );
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _Editor(session, initial),
  );
}

Future<void> showDiscoveryPlus(BuildContext context) async {
  await logDiscovery(DiscoveryEvent.paywall);
  if (!context.mounted) return;
  await Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const PlusView()));
}

Future<Set<int>?> chooseSources(
  BuildContext context,
  DiscoverySession session,
  Set<int> current, {
  Set<int>? allowed,
}) async {
  final selected = {...current};
  var query = '';
  return showDialog<Set<int>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, change) {
        final sources =
            session.sources.values
                .where(
                  (s) =>
                      (allowed == null || allowed.contains(s.id)) &&
                      s.title.toLowerCase().contains(query),
                )
                .toList()
              ..sort((a, b) => a.title.compareTo(b.title));
        return AlertDialog(
          title: Text(
            AppStrings.t(AppStringKeys.discoveryChooseSources, {
              'n': selected.length,
            }),
          ),
          content: SizedBox(
            width: 440,
            height: 420,
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: AppStrings.t(AppStringKeys.discoveryFindSource),
                  ),
                  onChanged: (s) =>
                      change(() => query = s.trim().toLowerCase()),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: sources.length,
                    itemBuilder: (_, i) {
                      final source = sources[i];
                      return CheckboxListTile(
                        value: selected.contains(source.id),
                        title: Text(source.title),
                        secondary: Icon(
                          source.kind == ChatKind.channel
                              ? Icons.campaign_outlined
                              : Icons.groups_outlined,
                        ),
                        onChanged: (value) => change(() {
                          if (value == true) {
                            selected.add(source.id);
                          } else {
                            selected.remove(source.id);
                          }
                        }),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => change(selected.clear),
              child: Text(AppStrings.t(AppStringKeys.discoveryClear)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(AppStrings.t(AppStringKeys.discoveryCancel)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, selected),
              child: Text(AppStrings.t(AppStringKeys.discoveryConfirm)),
            ),
          ],
        );
      },
    ),
  );
}

class _Editor extends StatefulWidget {
  final DiscoverySession session;
  final DiscoveryRule rule;
  const _Editor(this.session, this.rule);
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  DiscoverySession get s => widget.session;
  DiscoveryRule get initial => widget.rule;
  late final inputs = {
    for (final k in ['title', 'all', 'any', 'exclude', 'regex', 'senders'])
      k: TextEditingController(
        text: k == 'senders' ? initial.senders.join(',') : initial.data[k],
      ),
  };
  late Set<int> sources = initial.sources, blocked = initial.blocked;
  late String kind = initial.kind;
  late AlertMode mode = AlertMode.values[s.store.get('alert:${initial.id}')];
  late int hour = s.store.item(initial.id) == null
      ? 20
      : s.store.get('hour:${initial.id}');
  String status = '';
  bool busy = false;
  @override
  void dispose() {
    for (final c in inputs.values) {
      c.dispose();
    }
    super.dispose();
  }

  DiscoveryRule read() => initial.change({
    for (final x in inputs.entries)
      if (x.key != 'senders') x.key: x.value.text,
    'senders': inputs['senders']!.text
        .split(RegExp(r'[,\s，]+'))
        .where((x) => x.isNotEmpty)
        .toList(),
    'sources': sources.map((x) => '$x').toList(),
    'blocked': blocked.map((x) => '$x').toList(),
    'kind': kind,
    'paused': false,
    'archived': false,
  });
  Future<void> findSeries() async {
    final name = inputs['title']!.text.trim();
    if (!s.valid || name.isEmpty || busy) return;
    setState(() {
      busy = true;
      status = AppStrings.t(AppStringKeys.discoverySearching);
    });
    final candidates = <int>{};
    final chats = s.sources.keys.toList();
    var covered = 0;
    try {
      for (final chat in chats) {
        if (!mounted || !s.valid) return;
        try {
          final response = await s.query({
            '@type': 'searchChatMessages',
            'chat_id': chat,
            'query': name,
            'from_message_id': 0,
            'offset': 0,
            'limit': 10,
            'filter': {'@type': 'searchMessagesFilterEmpty'},
          });
          if (!s.sources.containsKey(chat)) continue;
          covered++;
          if ((response.objects('messages') ?? []).any(
            (row) =>
                s
                    .sample(chat, row)
                    ?.text
                    .toLowerCase()
                    .contains(name.toLowerCase()) ==
                true,
          )) {
            candidates.add(chat);
          }
        } catch (_) {}
        if (covered % 10 == 0 && mounted) {
          setState(
            () => status = AppStrings.t(AppStringKeys.discoverySearchProgress, {
              'n': covered,
              'total': chats.length,
            }),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (!mounted || !s.valid) return;
      status = AppStrings.t(AppStringKeys.discoverySearchResult, {
        'n': covered,
        'total': chats.length,
        'found': candidates.length,
      });
      if (candidates.isEmpty) return;
      final picked = await chooseSources(
        context,
        s,
        sources,
        allowed: {...candidates, ...sources},
      );
      if (picked != null && mounted) sources = picked;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit(bool preview) async {
    if (!s.valid || busy) return;
    setState(() {
      busy = true;
      status = '';
    });
    try {
      final rule = read();
      if (!preview) {
        if (!s.fits(rule)) {
          await logDiscovery(DiscoveryEvent.quota);
          if (!mounted) return;
          status = s.plus
              ? AppStrings.t(AppStringKeys.discoveryFull)
              : AppStrings.t(AppStringKeys.discoveryFreeLimit);
          if (!s.plus) await showDiscoveryPlus(context);
          return;
        }
        s.save(rule, mode, hour);
        if (mounted) Navigator.pop(context);
        return;
      }
      var covered = 0, checked = 0, hits = 0;
      final examples = <String>[];
      final candidates =
          s.sources.values.where((c) => rule.covers(c.id)).toList()
            ..sort((a, b) => b.lastMessageId.compareTo(a.lastMessageId));
      for (final source in candidates.take(8)) {
        if (!mounted || !s.valid) return;
        final List<Json> page;
        try {
          page = await s.history(source.id, limit: 30);
        } catch (_) {
          continue;
        }
        final rows = page
            .map((m) => s.sample(source.id, m))
            .whereType<Sample>()
            .toList();
        final matches = await matchSamples(
          [rule],
          rows,
          onTimeout: (_) => throw const FormatException('regex_timeout'),
        );
        covered++;
        checked += rows.length;
        for (final row in rows.where(
          (m) => matches[m.id]?.isNotEmpty == true,
        )) {
          hits++;
          if (examples.length < 3) {
            examples.add(
              '${source.title} · ${String.fromCharCodes(row.text.trim().runes.take(56))}',
            );
          }
        }
      }
      status = [
        AppStrings.t(AppStringKeys.discoveryPreviewResult, {
          'n': covered,
          'total': candidates.length,
          'checked': checked,
          'hits': hits,
        }),
        ...examples,
      ].join('\n');
    } on FormatException {
      status = AppStrings.t(AppStringKeys.discoveryInvalid);
    } catch (_) {
      status = AppStrings.t(AppStringKeys.discoveryRetryLater);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(String name, String label) => TextField(
    controller: inputs[name],
    maxLength: 256,
    decoration: InputDecoration(labelText: label, counterText: ''),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Discovery.shared,
    builder: (context, _) {
      if (!s.valid) return const SizedBox.shrink();
      final series = initial.series;
      String names(Set<int> ids) => ids
          .map(
            (x) =>
                s.sources[x]?.title ??
                AppStrings.t(AppStringKeys.discoveryMissing),
          )
          .join(AppStrings.t(AppStringKeys.listSeparator));
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  series
                      ? AppStrings.t(AppStringKeys.discoveryFollowSeries)
                      : AppStrings.t(AppStringKeys.discoveryFollowTopic),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                field(
                  'title',
                  series
                      ? AppStrings.t(AppStringKeys.discoverySeriesName)
                      : AppStrings.t(AppStringKeys.discoveryTerm),
                ),
                field('exclude', AppStrings.t(AppStringKeys.discoveryExclude)),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    series
                        ? AppStrings.t(AppStringKeys.discoverySeriesSources)
                        : AppStrings.t(AppStringKeys.discoveryScope),
                  ),
                  subtitle: Text(
                    sources.isEmpty
                        ? (series
                              ? AppStrings.t(AppStringKeys.discoveryChooseOne)
                              : AppStrings.t(AppStringKeys.discoveryMySources))
                        : names(sources),
                    maxLines: 2,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final value = await chooseSources(context, s, sources);
                    if (value != null && mounted) {
                      setState(() => sources = value);
                    }
                  },
                ),
                if (series)
                  TextButton.icon(
                    onPressed: busy ? null : findSeries,
                    icon: const Icon(Icons.travel_explore),
                    label: Text(
                      AppStrings.t(AppStringKeys.discoveryFindSeries),
                    ),
                  ),
                if (!series)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(AppStrings.t(AppStringKeys.discoveryBlocked)),
                    subtitle: Text(
                      blocked.isEmpty
                          ? AppStrings.t(AppStringKeys.discoveryNone)
                          : names(blocked),
                    ),
                    onTap: () async {
                      final value = await chooseSources(context, s, blocked);
                      if (value != null && mounted) {
                        setState(() => blocked = value);
                      }
                    },
                  ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(AppStrings.t(AppStringKeys.discoveryAdvanced)),
                  initiallyExpanded: initial.advanced,
                  children: [
                    field('all', AppStrings.t(AppStringKeys.discoveryAllWords)),
                    field('any', AppStrings.t(AppStringKeys.discoveryAnyWords)),
                    field(
                      'senders',
                      AppStrings.t(AppStringKeys.discoverySenders),
                    ),
                    field('regex', AppStrings.t(AppStringKeys.discoveryRegex)),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: kind,
                      items: [
                        for (final e in {
                          '': AppStrings.t(AppStringKeys.discoveryAllContent),
                          'messageText': AppStrings.t(
                            AppStringKeys.discoveryText,
                          ),
                          'messagePhoto': AppStrings.t(
                            AppStringKeys.discoveryPhoto,
                          ),
                          'messageVideo': AppStrings.t(
                            AppStringKeys.discoveryVideo,
                          ),
                          'messageDocument': AppStrings.t(
                            AppStringKeys.discoveryFile,
                          ),
                          'messageAudio': AppStrings.t(
                            AppStringKeys.discoveryMusic,
                          ),
                        }.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) => kind = v ?? '',
                    ),
                  ],
                ),
                DropdownButtonFormField<AlertMode>(
                  isExpanded: true,
                  initialValue: mode,
                  items: [
                    for (final m in AlertMode.values)
                      DropdownMenuItem(
                        value: m,
                        child: Text(
                          [
                            AppStrings.t(AppStringKeys.discoverySilent),
                            AppStrings.t(AppStringKeys.discoveryInstant),
                            AppStrings.t(AppStringKeys.discoveryDigest),
                          ][m.index],
                        ),
                      ),
                  ],
                  onChanged: (m) => setState(() => mode = m!),
                ),
                if (mode == AlertMode.digest)
                  DropdownButton<int>(
                    value: hour,
                    items: [
                      for (var h = 0; h < 24; h++)
                        DropdownMenuItem(
                          value: h,
                          child: Text(
                            AppStrings.t(AppStringKeys.discoveryDaily, {
                              'hour': h,
                            }),
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => hour = v!),
                  ),
                const SizedBox(height: 12),
                Text(AppStrings.t(AppStringKeys.discoveryLocalOnly)),
                if (status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(status),
                  ),
                if (busy) const LinearProgressIndicator(),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => submit(true),
                      child: Text(AppStrings.t(AppStringKeys.discoveryPreview)),
                    ),
                    FilledButton(
                      onPressed: busy ? null : () => submit(false),
                      child: Text(AppStrings.t(AppStringKeys.discoverySave)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Future<bool> confirmDiscovery(BuildContext c, String title, String message) =>
    showDialog<bool>(
      context: c,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppStrings.t(AppStringKeys.discoveryCancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(AppStrings.t(AppStringKeys.discoveryConfirm)),
          ),
        ],
      ),
    ).then((v) => v == true);

Future<void> discoverySettings(BuildContext context, DiscoverySession s) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => ListenableBuilder(
      listenable: Discovery.shared,
      builder: (ctx, _) {
        if (!s.valid) return const SizedBox.shrink();
        void message(String msg) {
          if (ctx.mounted) {
            ScaffoldMessenger.of(
              ctx,
            ).showSnackBar(SnackBar(content: Text(msg)));
          }
        }

        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(
                  AppStrings.t(AppStringKeys.discoverySettings),
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                subtitle: Text(AppStrings.t(AppStringKeys.discoverySyncHint)),
              ),
              SwitchListTile(
                title: Text(AppStrings.t(AppStringKeys.discoverySync)),
                subtitle: Text(
                  !s.cloudAllowed
                      ? AppStrings.t(AppStringKeys.discoveryVerify)
                      : s.failed
                      ? AppStrings.t(AppStringKeys.discoverySyncError)
                      : s.syncing
                      ? AppStrings.t(AppStringKeys.discoverySyncing)
                      : AppStrings.t(AppStringKeys.discoveryAccount),
                ),
                value: s.enabled,
                onChanged: s.syncing
                    ? null
                    : (v) {
                        if (!s.cloudAllowed && v) {
                          showDiscoveryPlus(ctx);
                          return;
                        }
                        if (v) {
                          s.store.enableCloud();
                          s.sync();
                        } else {
                          s.store.set('sync', 0);
                        }
                        s.signal();
                      },
              ),
              if (s.cloudAllowed)
                ListTile(
                  title: Text(AppStrings.t(AppStringKeys.discoveryClearCloud)),
                  enabled: !s.syncing,
                  onTap: () async {
                    if (await confirmDiscovery(
                          ctx,
                          AppStrings.t(AppStringKeys.discoveryClearTitle),
                          AppStrings.t(AppStringKeys.discoveryClearBody),
                        ) &&
                        s.valid) {
                      await s.sync(clear: true);
                      if (s.valid) {
                        message(
                          s.cleared
                              ? AppStrings.t(AppStringKeys.discoveryCleared)
                              : AppStrings.t(
                                  AppStringKeys.discoveryClearFailed,
                                ),
                        );
                      }
                    }
                  },
                ),
              ListTile(
                title: Text(AppStrings.t(AppStringKeys.discoveryExport)),
                subtitle: Text(AppStrings.t(AppStringKeys.discoveryBackupHint)),
                onTap: () async {
                  Directory? folder;
                  try {
                    folder = await (await getTemporaryDirectory()).createTemp(
                      'discovery',
                    );
                    if (!s.valid) return;
                    final file = await File(
                      '${folder.path}/navo.json',
                    ).writeAsString(s.store.exportFile());
                    if (ctx.mounted && s.valid) {
                      await exportLocalFile(
                        ctx,
                        path: file.path,
                        fileName: 'navo-discovery.json',
                        mimeType: 'application/json',
                        chooseLocation: true,
                      );
                    }
                  } catch (_) {
                    message(AppStrings.t(AppStringKeys.discoveryExportError));
                  } finally {
                    await folder?.delete(recursive: true);
                  }
                },
              ),
              ListTile(
                title: Text(AppStrings.t(AppStringKeys.discoveryImport)),
                onTap: () async {
                  try {
                    final result = await FilePicker.platform.pickFiles();
                    if (result == null || !s.valid) return;
                    final file = result.files.single;
                    if (file.size > 4194304) throw const FormatException();
                    final source = await File(file.path!).readAsString();
                    if (!s.valid || !ctx.mounted) return;
                    final rows = s.store.preview(source);
                    var added = 0, duplicates = 0, paused = 0, conflicts = 0;
                    final prepared = <String, Json>{};
                    final used = {
                      for (final series in [true, false])
                        series: s.active
                            .where((r) => r.series == series)
                            .length,
                    };
                    for (final entry in rows.entries) {
                      final id = entry.key;
                      final old = s.store.item(id);
                      var data = entry.value;
                      if (old == null) {
                        added++;
                        if (id.startsWith('rule:') ||
                            id.startsWith('series:')) {
                          final rule = DiscoveryRule.read(id, data);
                          final cap = s.plus ? (rule.series ? 100 : 30) : 3;
                          if (rule.enabled &&
                              (used[rule.series]! >= cap ||
                                  rule.advanced && !s.plus ||
                                  rule.sources.any(
                                    (id) => !s.sources.containsKey(id),
                                  ))) {
                            data = rule.change({'paused': true}).data;
                            paused++;
                          } else if (rule.enabled) {
                            used[rule.series] = used[rule.series]! + 1;
                          }
                        }
                      } else if (s.store.sameBackupItem(id, old, data)) {
                        duplicates++;
                        continue;
                      } else {
                        conflicts++;
                      }
                      prepared[id] = data;
                    }
                    if (await confirmDiscovery(
                          ctx,
                          AppStrings.t(AppStringKeys.discoveryImportTitle, {
                            'n': rows.length,
                          }),
                          AppStrings.t(AppStringKeys.discoveryImportBody, {
                            'added': added,
                            'duplicates': duplicates,
                            'conflicts': conflicts,
                            'paused': paused,
                          }),
                        ) &&
                        s.valid) {
                      s.store.restore(prepared);
                      s.configure();
                      message(AppStrings.t(AppStringKeys.discoveryImported));
                    }
                  } catch (_) {
                    message(AppStrings.t(AppStringKeys.discoveryBadBackup));
                  }
                },
              ),
              ListTile(
                title: Text(AppStrings.t(AppStringKeys.discoveryHidden)),
                subtitle: Text(
                  AppStrings.t(AppStringKeys.discoveryHiddenCount, {
                    'n': s.muted.length,
                  }),
                ),
                onTap: () async {
                  final value = await chooseSources(ctx, s, s.muted);
                  if (value != null && s.valid) s.prefs(s.hideMuted, value);
                },
              ),
              ListTile(
                title: Text(AppStrings.t(AppStringKeys.discoveryReset)),
                onTap: () async {
                  if (await confirmDiscovery(
                        ctx,
                        AppStrings.t(AppStringKeys.discoveryResetTitle),
                        AppStrings.t(AppStringKeys.discoveryResetBody),
                      ) &&
                      s.valid) {
                    s.resetInterest();
                    message(AppStrings.t(AppStringKeys.discoveryResetDone));
                  }
                },
              ),
            ],
          ),
        );
      },
    ),
  );
}
