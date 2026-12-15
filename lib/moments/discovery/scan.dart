part of 'discovery.dart';

bool eligibleMessage(Json raw) {
  return raw.boolean('has_protected_content') != true &&
      raw.boolean('can_be_saved') != false &&
      raw.obj('self_destruct_type') == null &&
      raw.obj('sending_state') == null &&
      raw.boolean('is_content_secret') != true &&
      raw.obj('content')?.boolean('is_secret') != true;
}

// A channel origin alone is insufficient if a forward was annotated or edited.
// Keep only a local equality key, never a caption or a copy of the message.
String? verifiedForward(Json raw, ChatMessage m) {
  final info = raw.obj('forward_info');
  final origin = info?.obj('origin');
  final id = origin?.int64('message_id'), chat = origin?.int64('chat_id');
  if (origin?.type != 'messageOriginChannel' ||
      id == null ||
      chat == null ||
      info?.obj('source') != null ||
      m.mediaAlbumId != 0 ||
      m.isEdited ||
      m.replyToMessageId != null) {
    return null;
  }
  final content = raw.obj('content');
  final media =
      content?.obj('video')?.obj('video') ??
      content?.obj('document')?.obj('document');
  final file = media?.obj('remote')?.str('unique_id');
  if (m.contentType != 'messageText' && (file == null || file.isEmpty)) {
    return null;
  }
  return sha256
      .convert(
        utf8.encode(
          jsonEncode([
            chat,
            id,
            m.contentType,
            content?.obj('text'),
            content?.obj('caption'),
            file,
          ]),
        ),
      )
      .toString();
}

String discoveryText(ChatMessage m) {
  final text = m.contentType == 'messageText' ? m.text : m.captionText;
  return [
    if (text.trim().isNotEmpty) text,
    if (m.document != null) m.document!.fileName,
  ].join('\n');
}

extension DiscoveryScan on DiscoverySession {
  Future<Json> query(Json request) async {
    if (!valid) throw StateError('session');
    final result =
        await (read?.call(request) ?? TdClient.shared.queryTo(request, client));
    if (!valid) throw StateError('session');
    return result;
  }

  Future<List<Json>> history(int chat, {int before = 0, int limit = 40}) async {
    if (!valid || !sources.containsKey(chat)) return [];
    final res = await historyRepository.raw(
      ConversationScope(accountId: store.owner, clientId: client, chatId: chat),
      {
        '@type': 'getChatHistory',
        'chat_id': chat,
        'from_message_id': before,
        'offset': 0,
        'limit': limit,
        'only_local': false,
      },
    );
    if (!valid || !sources.containsKey(chat)) throw StateError('source');
    if (res['messages'] is! List) throw StateError('missing history');
    return res.objects('messages') ?? [];
  }

  // Keep the last known list available offline. Unknown senders are not
  // admitted until the first full snapshot for this account is available.
  Future<void> refreshFilters() async {
    if (!valid || checkingFilters) return;
    checkingFilters = true;
    final generation = filterGeneration;
    if (!filtersReady && store.get('blockedReady') == 1) {
      blockedSenders.addAll(
        store.db
            .select("SELECT v FROM local WHERE k LIKE 'blocked:%'")
            .map((r) => r['v'] as int),
      );
      filtersReady = true;
      wake();
    }
    try {
      final ids = <int>{};
      var offset = 0;
      while (valid) {
        final response = await query({
          '@type': 'getBlockedMessageSenders',
          'block_list': {'@type': 'blockListMain'},
          'offset': offset,
          'limit': 100,
        });
        final senders = response.objects('senders') ?? [];
        for (final sender in senders) {
          final id = sender.int64('user_id') ?? sender.int64('chat_id');
          if (id != null) ids.add(id);
        }
        offset += senders.length;
        if (senders.isEmpty ||
            offset >= (response.integer('total_count') ?? offset)) {
          break;
        }
      }
      if (!valid || generation != filterGeneration) return;
      final changed = !setEquals(ids, blockedSenders);
      blockedSenders
        ..clear()
        ..addAll(ids);
      filtersReady = true;
      if (changed || store.get('blockedReady') == 0) {
        store.transaction(() {
          store.db.execute("DELETE FROM local WHERE k LIKE 'blocked:%'");
          for (final id in ids) {
            store.set('blocked:$id', id);
          }
          store.set('blockedReady', 1);
        });
        if (changed) invalidate();
      }
      wake();
      signal();
    } catch (_) {
      if (valid) Timer(const Duration(seconds: 30), refreshFilters);
    } finally {
      checkingFilters = false;
      if (valid && generation != filterGeneration) unawaited(refreshFilters());
    }
  }

  Future<ChatSummary?> verify(int chat) async {
    final epoch = sourceRevision(chat);
    final raw = await query({'@type': 'getChat', 'chat_id': chat});
    final type = raw.obj('type');
    final superId = type?.int64('supergroup_id'),
        basicId = type?.int64('basic_group_id');
    if (superId == null && basicId == null) return null;
    final group = await query(
      superId != null
          ? {'@type': 'getSupergroup', 'supergroup_id': superId}
          : {'@type': 'getBasicGroup', 'basic_group_id': basicId},
    );
    if (epoch != sourceRevision(chat)) throw StateError('membership changed');
    final status = group.obj('status');
    if (status?.type == null) throw StateError('membership');
    groupIds[superId ?? -basicId!] = chat;
    if (!isJoinedMemberStatus(status) ||
        group.boolean('is_direct_messages_group') == true ||
        raw.boolean('has_protected_content') == true ||
        raw.obj('block_list')?.type == 'blockListMain' ||
        blockedSenders.contains(chat)) {
      revoke(chat);
      return null;
    }
    final summary = TDParse.chat(raw);
    if (summary != null) {
      final added = !sources.containsKey(chat);
      sources[chat] = summary;

      if (added) signal();
    }
    return summary;
  }

  void revoke(int chat) {
    sources.remove(chat);
    _newest.remove(chat);
    _seenLive.removeWhere((e) => e.$1 == chat);

    _pending.remove(chat);
    _mutations[chat] = (_mutations[chat] ?? 0) + 1;
    store.remove(chat);
    store.db.execute("DELETE FROM local WHERE k LIKE ?", ['indexed:%:$chat']);
    signal();
  }

  Future<void> discover() async {
    if (!valid || _listing) return;
    _listing = true;
    try {
      for (final kind in ['chatListMain', 'chatListArchive']) {
        final list = {'@type': kind};
        var end = false;
        for (var count = 100; valid; count += 100) {
          final ids =
              (await query({
                '@type': 'getChats',
                'chat_list': list,
                'limit': count,
              })).int64Array('chat_ids') ??
              [];
          for (final chat in ids) {
            if (!_known.add(chat)) continue;
            if (chat < 0) _pending.add(chat);
          }
          wake();
          if (ids.length < count) {
            if (end) break;
            try {
              await query({
                '@type': 'loadChats',
                'chat_list': list,
                'limit': 100,
              });
            } on TdError catch (e) {
              if (e.code != 404) rethrow;
              end = true;
            }
            count -= 100;
          }
          await Future<void>.delayed(const Duration(milliseconds: 90));
        }
      }
    } catch (_) {
      if (valid) Timer(const Duration(seconds: 45), discover);
    } finally {
      _listing = false;
      if (!_working && _pending.isEmpty) {
        catchingUp = false;
        await deliver();
      }
      signal();
    }
  }

  void update(Json u) {
    final raw = u.obj('message');
    final chat =
        u.int64('chat_id') ??
        raw?.int64('chat_id') ??
        u.obj('chat')?.int64('id');
    switch (u.type) {
      case 'updateChatBlockList':
        if (chat == null) return;
        filterGeneration++;
        if (u.obj('block_list')?.type == 'blockListMain') {
          blockedSenders.add(chat);
          store.set('blocked:$chat', chat);
          if (chat < 0) revoke(chat);
        } else {
          blockedSenders.remove(chat);
          store.db.execute('DELETE FROM local WHERE k=?', ['blocked:$chat']);
        }
        invalidate();
        refreshFilters();
        return;
      case 'updateConnectionState':
        online = u.obj('state')?.type == 'connectionStateReady';
        if (!online) {
          catchingUp = true;
          _seenLive.clear();
        }
        if (u.obj('state')?.type == 'connectionStateReady') {
          _pending.addAll(sources.keys);
          refreshFilters();
          discover();
          sync();
          wake();
        }
        return;
      case 'updateSupergroup':
      case 'updateBasicGroup':
        final group = u.obj('supergroup') ?? u.obj('basic_group');
        final id = group?.int64('id') ?? 0;
        final source = groupIds[u.type == 'updateSupergroup' ? id : -id];
        if (source == null) return;
        if (!isJoinedMemberStatus(group?.obj('status')) ||
            group?.boolean('is_direct_messages_group') == true) {
          revoke(source);
        } else {
          _pending.add(source);
          wake();
        }
        return;
    }
    if (chat == null || chat >= 0) return;
    switch (u.type) {
      case 'updateNewChat':
      case 'updateChatPosition':
      case 'updateChatHasProtectedContent':
      case 'updateChatNotificationSettings':
        if (u.boolean('has_protected_content') == true) {
          revoke(chat);
          return;
        }
        if (u.type == 'updateChatPosition' && sources.containsKey(chat)) return;
        _pending.add(chat);
      case 'updateNewMessage':
        if (active.isEmpty) return;
        final id = raw?.int64('id') ?? 0;
        if (id <= 0 || raw?.obj('sending_state') != null) return;
        if (!active.any((r) => r.covers(chat))) return;
        _newest[chat] = max(id, _newest[chat] ?? 0);
        if (online &&
            !catchingUp &&
            (raw?.integer('date') ?? 0) * 1000 > discoveryNow() - 30000) {
          _seenLive.add((chat, id));
          if (_seenLive.length > 4096) _seenLive.remove(_seenLive.first);
        }
        _pending.add(chat);
      case 'updateMessageContent':
      case 'updateMessageEdited':
        if (active.isEmpty && !sources.containsKey(chat)) return;
        _mutations[chat] = (_mutations[chat] ?? 0) + 1;
        final id = u.int64('message_id');
        if (id == null) return;
        if (active.isNotEmpty ||
            store.db.select(
              'SELECT 1 FROM hits WHERE chat=? AND msg=? LIMIT 1',
              [chat, id],
            ).isNotEmpty) {
          _edits.add((chat, id));
        }
      case 'updateDeleteMessages':
        if (u.boolean('from_cache') == true) return;
        _mutations[chat] = (_mutations[chat] ?? 0) + 1;
        for (final id in u.int64Array('message_ids') ?? <int>[]) {
          _invalidMessages.add((chat, id));
          if (_invalidMessages.length > 4096) {
            _invalidMessages.remove(_invalidMessages.first);
          }
          if (_newest[chat] == id) _newest.remove(chat);
          if (store.latest(chat) == id) {
            _pending.add(chat);
            wake();
          }
          store.remove(chat, id);
          _edits.remove((chat, id));
        }
        signal();
        return;
      default:
        return;
    }
    wake();
  }

  void wake() {
    if (_working || !valid || !filtersReady) return;
    _wake ??= Timer(const Duration(milliseconds: 160), () {
      _wake = null;
      _pump();
    });
  }

  Future<void> _pump() async {
    if (!valid || _working) return;
    _working = true;
    try {
      while (valid && (_pending.isNotEmpty || _edits.isNotEmpty)) {
        final edit = _edits.firstOrNull;
        final chat = edit?.$1 ?? _pending.first;
        if (edit != null) {
          _edits.remove(edit);
        } else {
          _pending.remove(chat);
        }
        try {
          final newest = _newest.remove(chat);
          if (newest != null) store.noteLatest(chat, newest);
          final source = await verify(chat);
          if (source == null || !valid) continue;
          final rev = revision, v = _mutations[chat];
          final relevant = active
              .where((r) => r.covers(chat) && !timedOut.contains(r.id))
              .toList();
          if (edit != null) {
            final raw = await query({
              '@type': 'getMessage',
              'chat_id': chat,
              'message_id': edit.$2,
            });
            if (!await index(chat, [raw], relevant, rev, v) &&
                valid &&
                !deleted(chat, edit.$2)) {
              _edits.add(edit);
            }
          } else if (relevant.isNotEmpty) {
            if (newest != null &&
                newest <= store.checked(chat) &&
                source.lastMessageId <= store.checked(chat)) {
              _edits.add((chat, newest));
            } else {
              await catchUp(source, relevant, rev, v, latest: newest ?? 0);
            }
          }
        } catch (error) {
          if (valid &&
              error is TdError &&
              (error.code == 403 || error.code == 404)) {
            if (edit == null) {
              revoke(chat);
            } else {
              store.remove(chat, edit.$2);
              signal();
            }
            continue;
          }
          if (valid) {
            Timer(const Duration(seconds: 35), () {
              if (valid) {
                if (edit != null) {
                  _edits.add(edit);
                } else {
                  _pending.add(chat);
                }
                wake();
              }
            });
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 24));
      }
    } finally {
      _working = false;
      if (!_listing) catchingUp = false;
      signal();
      await deliver();
    }
  }

  Future<void> catchUp(
    ChatSummary source,
    List<DiscoveryRule> relevant,
    int rev,
    int? version, {
    int latest = 0,
  }) async {
    final chat = source.id,
        last = max(max(source.lastMessageId, latest), store.latest(source.id));
    final checked = store.checked(chat);
    final initial = relevant
        .where((r) => store.get('indexed:${r.id}:$chat') == 0)
        .toList();
    if (checked >= last && initial.isEmpty) return;
    // An account can create a rule offline before this chat has a checkpoint.
    // Read back to activation even if TDLib returns only one recent message.
    final since = checked == 0
        ? relevant
              .map((rule) => store.get('since:${rule.id}'))
              .where((v) => v > 0)
              .fold<int>(0, (a, b) => a == 0 ? b : min(a, b))
        : 0;
    var before = 0, top = 0;
    while (valid && revision == rev && version == _mutations[chat]) {
      final page = await history(chat, before: before);
      if (page.isEmpty && before == 0 && last > checked) {
        throw StateError('history not ready');
      }
      if (before == 0) {
        top = page.firstOrNull?.int64('id') ?? 0;
        if (top < last) throw StateError('incomplete');
      }
      final oldest = page.lastOrNull?.int64('id') ?? 0;
      if (before > 0 && oldest >= before) throw StateError('stalled');
      final finished = checked == 0
          ? since == 0 ||
                page.isEmpty ||
                (page.last.integer('date') ?? 0) * 1000 < since
          : oldest <= checked;
      final rows = page
          .where((m) => (m.int64('id') ?? 0) > checked || initial.isNotEmpty)
          .toList();
      if (!await index(
        chat,
        rows,
        relevant,
        rev,
        version,
        through: finished ? top : null,
        alerts: true,
      )) {
        break;
      }
      if (finished) {
        for (final rule in initial) {
          store.set('indexed:${rule.id}:$chat', 1);
        }
        return;
      }
      before = oldest;
      await Future<void>.delayed(const Duration(milliseconds: 45));
    }
    if (valid && sources.containsKey(chat)) _pending.add(chat);
  }

  Sample? sample(int chat, Json raw) {
    if (!eligibleMessage(raw)) return null;
    final m = TDParse.message(raw);
    if (m == null ||
        m.id <= 0 ||
        m.isService ||
        deleted(chat, m.id) ||
        hiddenMessage(m)) {
      return null;
    }
    final c = raw.obj('content');
    final file =
        c?.obj('video')?.str('file_name') ??
        c?.obj('audio')?.str('file_name') ??
        '';
    return Sample(
      chat,
      m.id,
      m.date,
      m.senderId ?? 0,
      '${discoveryText(m)}\n$file',
      m.contentType ?? '',
      origin: verifiedForward(raw, m),
    );
  }

  Future<bool> index(
    int chat,
    List<Json> page,
    List<DiscoveryRule> filters,
    int rev,
    int? version, {
    int? through,
    bool alerts = false,
    Set<String>? only,
  }) async {
    final rows = [
      for (final row in page)
        sample(chat, row) ?? Sample(chat, row.int64('id') ?? 0, 0, 0, '', ''),
    ];
    final result = await matchSamples(
      filters,
      rows.where((s) => s.date > 0).toList(),
      onTimeout: timedOut.add,
    );
    if (!valid ||
        revision != rev ||
        version != _mutations[chat] ||
        !sources.containsKey(chat)) {
      return false;
    }
    final due = <int, int>{};
    final now = DateTime.now();
    for (final row in rows) {
      final live = _seenLive.remove((chat, row.id));
      if (!alerts) continue;
      for (final rule in result[row.id] ?? const <String>[]) {
        if (row.date * 1000 < store.get('since:$rule')) continue;
        final mode = AlertMode.values[store.get('alert:$rule')];
        if (mode == AlertMode.silent) continue;
        final hour = store.get('hour:$rule');
        final date = DateTime.fromMillisecondsSinceEpoch(row.date * 1000);
        final digest = DateTime(
          date.year,
          date.month,
          date.day + (date.hour >= hour ? 1 : 0),
          hour,
        );
        final time = mode == AlertMode.digest
            ? digest.millisecondsSinceEpoch
            : live
            ? 1
            : now.millisecondsSinceEpoch;
        due[row.id] = min(due[row.id] ?? time, time);
      }
    }
    store.saveBatch(
      chat,
      rows,
      result,
      through: through,
      only: only ?? filters.map((r) => r.id).toSet(),
      notifyAt: due,
    );
    if (result.values.any((ids) => ids.isNotEmpty)) {
      eventOnce(DiscoveryEvent.firstHit);
      signal();
    }
    if (due.containsValue(1)) {
      Timer(const Duration(seconds: 2), () => deliver(liveOnly: true));
    }
    return true;
  }

  Future<void> older(DiscoveryRule r) async {
    for (final chat in r.sources) {
      if (!valid || !sources.containsKey(chat)) continue;
      final key = (chat, r.id);
      if (!_historical.add(key)) continue;
      try {
        final rev = revision, v = _mutations[chat];
        final before = _historyPage[key] ?? 0;
        if (before < 0) continue;
        final page = await history(chat, before: before, limit: 80);
        if (await index(chat, page, [r], rev, v, only: {r.id})) {
          _historyPage[key] = page.lastOrNull?.int64('id') ?? -1;
        }
      } finally {
        _historical.remove(key);
        signal();
      }
    }
  }

  Future<void> deliver({bool liveOnly = false}) async {
    if (!valid || !filtersReady || _delivering || (!liveOnly && scanning)) {
      return;
    }
    _delivering = true;
    try {
      final ids = active
          .where((r) => store.get('alert:${r.id}') != 0)
          .map((e) => e.id)
          .toSet();
      final due = store.db.select(
        'SELECT * FROM alerts WHERE due>0 AND due<=?',
        [liveOnly ? 1 : discoveryNow()],
      );
      final summary = <(int, int)>[];
      void consume((int, int) target) {
        if (valid) {
          store.db.execute('UPDATE alerts SET due=0 WHERE chat=? AND msg=?', [
            target.$1,
            target.$2,
          ]);
        }
      }

      for (final row in due) {
        if (!valid) return;
        final chat = row['chat'] as int, msg = row['msg'] as int;
        final target = (chat, msg);
        if (!sources.containsKey(chat)) continue;
        final hit = store.db
            .select(
              'SELECT rule,date FROM hits WHERE chat=? AND msg=? AND hidden=0',
              [chat, msg],
            )
            .where((r) => ids.contains(r['rule']))
            .firstOrNull;
        if (hit == null ||
            store.get('seen:$chat:$msg') != 0 ||
            store.get('opened:$chat:$msg') != 0) {
          consume(target);
          continue;
        }
        try {
          final raw = await query({
            '@type': 'getMessage',
            'chat_id': chat,
            'message_id': msg,
          });
          if (!valid) return;
          if (!sources.containsKey(chat) || sample(chat, raw) == null) {
            consume(target);
            continue;
          }
        } on TdError catch (e) {
          if (e.code == 404 || e.code == 403) consume(target);
          continue;
        } catch (_) {
          continue;
        }
        if (row['due'] == 1 &&
            discoveryNow() - (hit['date'] as int) * 1000 < 30000) {
          if (await NotificationController.shared.presentDiscovery(
            slot: slot,
            client: client,
            targets: [target],
            summary: false,
          )) {
            consume(target);
          }
        } else {
          summary.add(target);
        }
      }
      if (valid &&
          summary.isNotEmpty &&
          await NotificationController.shared.presentDiscovery(
            slot: slot,
            client: client,
            targets: summary,
            summary: true,
          ) &&
          valid) {
        store.transaction(() {
          for (final target in summary) {
            consume(target);
          }
        });
      }
    } catch (_) {
      // The ledger and durable pending rows make retry safe after transient errors.
    } finally {
      _delivering = false;
    }
  }
}
