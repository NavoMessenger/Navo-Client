part of 'moments_view.dart';

ChatMessage? _visibleMessage(Json raw, DiscoverySession? s) {
  if (!eligibleMessage(raw) || s?.valid == false) return null;
  final message = TDParse.message(raw);
  if (message == null ||
      message.excludedFromDiscovery ||
      (s?.hiddenMessage(message) ??
          KeywordBlocker.shared.matchesMessage(message))) {
    return null;
  }
  if (s?.deleted(message.chatId ?? 0, message.id) == true) return null;
  return message;
}

bool _visibleComment(ChannelPostComment c, DiscoverySession? session) {
  if (session == null) return true;
  return session.valid &&
      !session.deleted(c.chatId, c.messageId) &&
      (c.source == null || !session.hiddenMessage(c.source!));
}

ChannelPost? _fromRaw(ChatSummary chat, Json raw) {
  final m = _visibleMessage(raw, Discovery.shared.current);
  if (m == null || m.isService) return null;
  return ChannelPost(
    channel: chat,
    message: m,
    origin: verifiedForward(raw, m),
  );
}

Future<ChannelPost?> _loadHit(DiscoverySession s, int chat, int id) async {
  final raw = await s.query({
    '@type': 'getMessage',
    'chat_id': chat,
    'message_id': id,
  });
  final source = s.sources[chat];
  if (source == null ||
      s.store.db.select(
        'SELECT 1 FROM hits WHERE chat=? AND msg=? AND hidden=0 LIMIT 1',
        [chat, id],
      ).isEmpty) {
    return null;
  }
  return _fromRaw(source, raw);
}

class _Projection {
  final items = <ChannelPost>[];
  final latest = <ChannelPost>[];
  final reasons = <ChannelPost, String>{};
  final copies = <ChannelPost, List<ChannelPost>>{};
  _Projection(DiscoverySession? s, List<ChannelPost> posts) {
    if (s == null || !s.valid) {
      latest.addAll(posts);
      items.addAll(posts);
      return;
    }
    final hidden = s.muted;
    final enabled = {for (final r in s.active) r.id: r};
    final tags = s.store.feedRules({
      for (final post in posts)
        for (final message in post.messages) (post.channel.id, message.id),
    });
    final signals = <String, int>{
      for (final row in s.store.db.select(
        "SELECT * FROM local WHERE k LIKE 'affinity:%' OR k LIKE 'seen:%' OR k LIKE 'topic:%' ORDER BY rowid DESC LIMIT 5000",
      ))
        row['k'] as String: row['v'] as int,
    };
    final candidates = <Candidate, ChannelPost>{};
    final origins = <String, ChannelPost>{};
    final hideMuted = s.hideMuted;
    posts.sort((a, b) => b.message.date.compareTo(a.message.date));
    for (final post in posts) {
      final chat = post.channel.id, m = post.message;
      if (!s.sources.containsKey(chat) ||
          hidden.contains(chat) ||
          hideMuted && post.channel.isMuted ||
          post.messages.any(s.hiddenMessage)) {
        continue;
      }
      final hits = {
        for (final msg in post.messages)
          for (final id in tags[(chat, msg.id)] ?? const <String>[])
            ?enabled[id],
      };
      if (post.channel.kind == ChatKind.group && hits.isEmpty) continue;
      if (post.origin case final origin?) {
        final other = origins[origin];
        if (other != null) {
          (copies[other] ??= []).add(post);
          continue;
        }
        origins[origin] = post;
      }
      final affinity = signals['affinity:$chat'] ?? 0;
      if (hits.isNotEmpty) {
        reasons[post] = hits
            .map(
              (r) =>
                  '${r.series ? AppStrings.t(AppStringKeys.discoverySeries) : AppStrings.t(AppStringKeys.discoveryRadar)} · ${r.title}',
            )
            .join('  ');
      } else if (affinity > 2) {
        reasons[post] = AppStrings.t(AppStringKeys.discoveryFrequent);
      }
      final candidate = (
        chat: chat,
        id: m.id,
        date: m.date,
        views: m.viewCount,
        interest: affinity + sharedInterest(discoveryText(m), signals),
        seen: signals.containsKey('seen:$chat:${m.id}'),
        followed: hits.isNotEmpty,
        series: hits.any((r) => r.series),
      );
      candidates[candidate] = post;
    }
    latest.addAll(candidates.values);
    items.addAll(
      recommend(
        candidates.keys.toList(),
        discoveryNow() ~/ 1000,
      ).map((c) => candidates[c]!),
    );
  }
}

class _PostInfo extends StatelessWidget {
  final ChannelPost post;
  final String? reason;
  final List<ChannelPost> copies;
  const _PostInfo({required this.post, this.reason, required this.copies});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 12, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            reason ?? AppStrings.t(AppStringKeys.discoveryForward),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: AppTheme.brand),
          ),
        ),
        if (copies.isNotEmpty)
          PopupMenuButton<ChannelPost>(
            onSelected: (p) => openChannelPostOriginal(context, p),
            itemBuilder: (_) => [
              for (final p in [post, ...copies])
                PopupMenuItem(value: p, child: Text(p.channel.title)),
            ],
            child: Text(
              '${AppStrings.t(AppStringKeys.discoverySourceCount, {'n': copies.length + 1})} ▾',
            ),
          ),
      ],
    ),
  );
}

class _Dwell extends StatefulWidget {
  final ChannelPost post;
  final Widget child;
  const _Dwell({required this.post, required this.child});
  @override
  State<_Dwell> createState() => _DwellState();
}

class _DwellState extends State<_Dwell> {
  Timer? timer;
  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ViewportVisibility(
    useGlobalBounds: true,
    onVisibilityChanged: (visible) {
      timer?.cancel();
      if (visible) {
        timer = Timer(const Duration(milliseconds: 1400), () {
          if (!mounted ||
              !TickerMode.valuesOf(context).enabled ||
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed ||
              ModalRoute.of(context)?.isCurrent == false) {
            return;
          }
          Discovery.shared.current?.dwell(
            widget.post.channel.id,
            widget.post.message.id,
            message: widget.post.message,
          );
        });
      }
    },
    builder: (_, _) => widget.child,
  );
}

class _RulesPane extends StatefulWidget {
  final DiscoverySession session;
  final bool series;
  final ValueChanged<ChannelPost> open;
  const _RulesPane({
    required this.session,
    required this.series,
    required this.open,
  });
  @override
  State<_RulesPane> createState() => _RulesPaneState();
}

class _RulesPaneState extends State<_RulesPane>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  DiscoverySession get s => widget.session;
  bool get series => widget.series;
  String? selected;
  int limit = 50;
  bool loading = false;
  Future<void> manage(DiscoveryRule r, String action) async {
    final id = r.id;
    switch (action) {
      case 'edit':
        await editDiscovery(context, series: series, rule: r);
      case 'remove':
        if (await confirmDiscovery(
              context,
              AppStrings.t(AppStringKeys.discoveryDeleteTitle, {
                'title': r.title,
              }),
              AppStrings.t(AppStringKeys.discoveryDeleteBody),
            ) &&
            s.valid) {
          s.delete(id);
        }
      case 'toggle':
      case 'archive':
        final next = r.change({
          'paused':
              action == 'toggle' &&
              r.enabled &&
              s.active.any((x) => x.id == id),
          'archived': action == 'archive',
        });
        if (s.fits(next)) {
          s.save(
            next,
            AlertMode.values[s.store.get('alert:$id')],
            s.store.get('hour:$id'),
          );
        } else if (!s.plus &&
            !next.advanced &&
            await confirmDiscovery(
              context,
              AppStrings.t(AppStringKeys.discoverySwitchTitle),
              AppStrings.t(AppStringKeys.discoverySwitchBody),
            ) &&
            s.valid) {
          s.store.set('used:$id', discoveryNow());
          s.store.put(id, next.data);
          s.configure();
        } else if (mounted && s.valid && next.advanced && !s.plus) {
          await showDiscoveryPlus(context);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!s.valid) return const SizedBox.shrink();
    final rules = s.rules.where((r) => r.series == series).toList();
    final enabled = s.active
        .where((r) => r.series == series)
        .map((r) => r.id)
        .toSet();
    final current = rules.where((r) => r.id == selected).firstOrNull;
    final name = series
        ? AppStrings.t(AppStringKeys.discoveryCollections)
        : AppStrings.t(AppStringKeys.discoveryRadar);
    final pageSize = current == null ? 1000 + limit - 50 : limit;
    final page = s.store.hits(
      rule: current?.id,
      limit: pageSize + 1,
      rules: current == null ? enabled : null,
    );
    final hasMore = page.length > pageSize;
    final hits = page
        .take(pageSize)
        .where(
          (h) =>
              s.sources.containsKey(h.chat) &&
              (current != null || enabled.contains(h.rule)),
        )
        .toList();
    final grouped = <Object, List<Hit>>{};
    for (final h in hits) {
      (grouped[h.origin ?? (h.chat, h.id)] ??= []).add(h);
    }
    final list = grouped.values.toList();
    if (current != null && series && hits.every((h) => h.episode != null)) {
      list.sort((a, b) => b.first.episode!.compareTo(a.first.episode!));
    }
    final playback = series
        ? s.store.playbackSnapshot()
        : const <String, Json>{};
    final last = series ? resumeHits(list, playback) : null;
    return ListView.builder(
      key: PageStorageKey('rules-$series'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 96),
      itemCount: list.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$name · ${enabled.length} / ${s.plus ? (series ? 100 : 30) : 3}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(
                      series
                          ? AppStrings.t(AppStringKeys.discoveryFollowSeries)
                          : AppStrings.t(AppStringKeys.discoveryFollowTopic),
                    ),
                    onPressed: () => editDiscovery(context, series: series),
                  ),
                ],
              ),
              if (rules.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 36,
                    horizontal: 12,
                  ),
                  child: Text(
                    series
                        ? AppStrings.t(AppStringKeys.discoverySeriesHint)
                        : AppStrings.t(AppStringKeys.discoveryRadarHint),
                    textAlign: TextAlign.center,
                  ),
                ),
              if (rules.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    current?.title ??
                        AppStrings.t(AppStringKeys.discoveryAllUpdates),
                  ),
                  subtitle: Text(
                    s.scanning
                        ? AppStrings.t(AppStringKeys.discoveryChecking)
                        : AppStrings.t(AppStringKeys.discoveryManage, {
                            'n': s.sources.length,
                            'name': name,
                          }),
                  ),
                  children: [
                    ListTile(
                      title: Text(
                        AppStrings.t(AppStringKeys.discoveryAllUpdates),
                      ),
                      onTap: () => setState(() => selected = null),
                    ),
                    for (final r in rules)
                      ListTile(
                        selected: selected == r.id,
                        title: Text(
                          r.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          s.timedOut.contains(r.id)
                              ? AppStrings.t(
                                  AppStringKeys.discoveryRegexTimeout,
                                )
                              : s.store.draft(r.id)
                              ? AppStrings.t(AppStringKeys.discoveryDraft)
                              : r.archived
                              ? AppStrings.t(AppStringKeys.discoveryArchived)
                              : r.paused
                              ? AppStrings.t(AppStringKeys.discoveryPaused)
                              : !enabled.contains(r.id)
                              ? AppStrings.t(AppStringKeys.discoveryOverLimit)
                              : r.sources.any((x) => !s.sources.containsKey(x))
                              ? AppStrings.t(AppStringKeys.discoverySomeMissing)
                              : r.sources.isEmpty
                              ? AppStrings.t(AppStringKeys.discoveryAllSources)
                              : AppStrings.t(
                                  AppStringKeys.discoverySourceCount,
                                  {'n': r.sources.length},
                                ),
                        ),
                        onTap: () {
                          s.store.set('used:${r.id}', discoveryNow());
                          setState(() {
                            selected = r.id;
                            limit = 50;
                          });
                        },
                        trailing: PopupMenuButton<String>(
                          onSelected: (action) => manage(r, action),
                          itemBuilder: (_) => [
                            for (final e in {
                              'edit': AppStrings.t(AppStringKeys.discoveryEdit),
                              'toggle': enabled.contains(r.id)
                                  ? AppStrings.t(AppStringKeys.discoveryPause)
                                  : AppStrings.t(AppStringKeys.discoveryEnable),
                              'archive': AppStrings.t(
                                AppStringKeys.discoveryArchive,
                              ),
                              'remove': AppStrings.t(
                                AppStringKeys.discoveryDelete,
                              ),
                            }.entries)
                              PopupMenuItem(value: e.key, child: Text(e.value)),
                          ],
                        ),
                      ),
                  ],
                ),
              if (last != null)
                _HitRow(
                  key: ValueKey('continue-${last.first}'),
                  session: s,
                  hits: last,
                  open: widget.open,
                  resume: true,
                ),
              if (list.isEmpty && rules.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(
                    AppStrings.t(AppStringKeys.discoveryNoMatches),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          );
        }
        if (i == list.length + 1) {
          return hasMore ||
                  (current != null && enabled.contains(current.id) && series)
              ? TextButton(
                  onPressed: loading
                      ? null
                      : () async {
                          setState(() => loading = true);
                          try {
                            if (!hasMore && current != null) {
                              await s.older(current);
                            }
                            limit += 80;
                          } catch (_) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    AppStrings.t(AppStringKeys.discoveryFailed),
                                  ),
                                ),
                              );
                            }
                          } finally {
                            if (mounted) setState(() => loading = false);
                          }
                        },
                  child: Text(
                    loading
                        ? AppStrings.t(AppStringKeys.discoveryCatchingUp)
                        : AppStrings.t(AppStringKeys.discoveryOlder),
                  ),
                )
              : const SizedBox.shrink();
        }
        final group = list[i - 1];
        return _HitRow(
          key: ValueKey((
            group.first,
            s.sourceRevision(group.first.chat),
            s.revision,
          )),
          session: s,
          hits: group,
          open: widget.open,
        );
      },
    );
  }
}

class _HitRow extends StatefulWidget {
  final DiscoverySession session;
  final List<Hit> hits;
  final ValueChanged<ChannelPost> open;
  final bool resume;
  const _HitRow({
    super.key,
    required this.session,
    required this.hits,
    required this.open,
    this.resume = false,
  });
  @override
  State<_HitRow> createState() => _HitRowState();
}

class _HitRowState extends State<_HitRow> {
  static const _watchAction = 'watch';
  DiscoverySession get s => widget.session;
  Hit get h => widget.hits.first;
  late final post = _loadHit(s, h.chat, h.id);
  @override
  Widget build(BuildContext context) => FutureBuilder<ChannelPost?>(
    future: post,
    builder: (context, snapshot) {
      if (!s.valid || !s.sources.containsKey(h.chat)) {
        return const SizedBox.shrink();
      }
      final p = snapshot.data;
      if (p == null || s.hiddenMessage(p.message)) {
        return snapshot.connectionState == ConnectionState.done
            ? const SizedBox.shrink()
            : const SizedBox(height: 80);
      }
      final series = h.rule.startsWith('series:');
      final progress = series ? s.playback(h.chat, h.id) : null;
      final watched = progress?['watched'] == true;
      final titles = s.rules
          .where((r) => widget.hits.any((hit) => r.id == hit.rule))
          .map((r) => r.title)
          .join(' · ');
      final text = discoveryText(p.message).trim();
      final pos = (progress?['position'] as int? ?? 0) ~/ 1000;
      final fresh = s.store.get('opened:${h.chat}:${h.id}') == 0;
      return Card(
        elevation: 0,
        child: ListTile(
          leading: Icon(
            widget.resume
                ? Icons.play_circle
                : watched
                ? Icons.check_circle_outline
                : series
                ? Icons.video_library_outlined
                : Icons.radar,
            color: fresh ? AppTheme.brand : null,
          ),
          title: Text(
            text.isEmpty ? titles : text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              if (widget.resume)
                watched
                    ? AppStrings.t(AppStringKeys.discoveryLastWatched)
                    : AppStrings.t(AppStringKeys.discoveryResume),
              titles,
              p.channel.title,
              if (widget.hits.map((e) => e.chat).toSet().length > 1)
                AppStrings.t(AppStringKeys.discoveryMultiple),
              if (watched)
                AppStrings.t(AppStringKeys.discoveryWatched)
              else if (pos > 0)
                AppStrings.t(AppStringKeys.discoveryPosition, {'n': pos}),
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () {
            s.store.set('opened:${h.chat}:${h.id}', discoveryNow());
            s.store.set('used:${h.rule}', discoveryNow());
            s.signal();
            s.eventOnce(
              widget.resume ? DiscoveryEvent.resume : DiscoveryEvent.hitOpen,
            );
            if (widget.resume && p.message.video != null) {
              showAdaptiveMediaRoute<void>(
                context: context,
                builder: (_) => VideoPlayerView(
                  video: p.message.video!,
                  thumb: p.message.image,
                  width: p.message.imageWidth,
                  height: p.message.imageHeight,
                  sourceChatId: h.chat,
                  messageId: h.id,
                ),
              );
            } else {
              widget.open(p);
            }
          },
          trailing: PopupMenuButton<String>(
            itemBuilder: (_) => [
              for (final key
                  in widget.hits.map((entry) => (entry.chat, entry.id)).toSet())
                PopupMenuItem(
                  value: 'open:${key.$1}:${key.$2}',
                  child: Text(
                    AppStrings.t(AppStringKeys.discoveryOriginal, {
                      'title': s.sources[key.$1]?.title ?? '',
                    }),
                  ),
                ),
              if (series)
                PopupMenuItem(
                  value: _watchAction,
                  child: Text(
                    watched
                        ? AppStrings.t(AppStringKeys.discoveryRewatch)
                        : AppStrings.t(AppStringKeys.discoveryMarkWatched),
                  ),
                ),
              for (final hit in widget.hits)
                PopupMenuItem(
                  value: 'hide:${widget.hits.indexOf(hit)}',
                  child: Text(
                    AppStrings.t(AppStringKeys.discoveryRemove, {
                      'title':
                          s.rules
                              .where((r) => r.id == hit.rule)
                              .firstOrNull
                              ?.title ??
                          '',
                    }),
                  ),
                ),
            ],
            onSelected: (v) {
              if (!s.valid) return;
              if (v.startsWith('open:')) {
                final parts = v.split(':');
                final chat = s.sources[int.parse(parts[1])];
                if (chat != null) {
                  NavoRouter.openChatById(
                    context,
                    chatId: chat.id,
                    title: chat.title,
                    messageId: int.parse(parts[2]),
                  );
                }
              } else if (v == _watchAction) {
                s.progress(
                  h.chat,
                  h.id,
                  0,
                  progress?['duration'] ?? 0,
                  watched: !watched,
                );
              } else {
                s.store.hide(widget.hits[int.parse(v.split(':').last)]);
                s.signal();
              }
            },
          ),
        ),
      );
    },
  );
}
