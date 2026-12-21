import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../app/navo_router.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

class CallHistoryPage extends StatefulWidget {
  const CallHistoryPage({super.key});
  @override
  State<CallHistoryPage> createState() => _CallHistoryState();
}

class _CallHistoryState extends State<CallHistoryPage> {
  final td = TdClient.shared;
  late final int slot, id;
  bool onlyMissed = false, busy = false, failed = false, more = true;
  int run = 0;
  String offset = '';
  final calls = <(int, int), TdObject>{};
  final names = <int, String>{};
  bool get active => mounted && td.isClientActiveForSlot(slot, id);

  @override
  void initState() {
    super.initState();
    slot = td.activeSlot;
    id = td.requestClientId;
    load();
  }

  Future<void> load({bool reset = false}) async {
    if (!active || (!reset && (busy || !more))) return;
    final token = ++run;
    setState(() {
      if (reset) {
        offset = '';
        calls.clear();
        more = true;
      }
      busy = true;
      failed = false;
    });
    try {
      final page = await td.queryTo({
        '@type': 'searchCallMessages',
        'offset': offset,
        'limit': 40,
        'only_missed': onlyMissed,
      }, id);
      if (!active || token != run) return;
      final items = page.objects('messages') ?? <TdObject>[];
      final ids = items
          .map((m) => m.int64('chat_id'))
          .whereType<int>()
          .where((v) => !names.containsKey(v))
          .toSet();
      await Future.wait(
        ids.map((chat) async {
          try {
            final info = await td.queryTo({
              '@type': 'getChat',
              'chat_id': chat,
            }, id);
            if (active) names[chat] = info.str('title') ?? '$chat';
          } catch (_) {}
        }),
      );
      if (!active || token != run) return;
      for (final m in items) {
        final chat = m.int64('chat_id'), mid = m.int64('id');
        if (chat != null && mid != null) calls[(chat, mid)] = m;
      }
      final next = page.str('next_offset') ?? '';
      more = next.isNotEmpty && next != offset;
      offset = next;
    } catch (_) {
      if (active && token == run) failed = true;
    } finally {
      if (active && token == run) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: NavoGlassAppBar(
      title: Text(AppStrings.t(AppStringKeys.navoCallHistory)),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          onPressed: () => load(reset: true),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          FilterChip(
            label: Text(AppStrings.t(AppStringKeys.messageBubbleCallMissed)),
            selected: onlyMissed,
            onSelected: (v) {
              onlyMissed = v;
              load(reset: true);
            },
          ),
          Expanded(
            child: ListView.builder(
              itemCount: calls.length + 1,
              itemBuilder: (ctx, i) {
                if (i == calls.length) {
                  if (busy) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (!more && calls.isEmpty) {
                    return const Center(
                      child: Icon(Icons.phone_disabled_outlined),
                    );
                  }
                  if (!more) return const SizedBox.shrink();
                  return TextButton(
                    onPressed: load,
                    child: Text(
                      failed
                          ? AppStrings.t(AppStringKeys.summaryRetry)
                          : MaterialLocalizations.of(ctx).moreButtonTooltip,
                    ),
                  );
                }
                final e = calls.entries.elementAt(i),
                    chat = calls.entries.elementAt(i).key.$1;
                final m = e.value, c = m.obj('content');
                final missed =
                    c?.obj('discard_reason')?.type == 'callDiscardReasonMissed';
                final duration = c?.integer('duration') ?? 0;
                return ListTile(
                  leading: Icon(
                    missed
                        ? Icons.call_missed
                        : m['is_outgoing'] == true
                        ? Icons.call_made
                        : Icons.call_received,
                    color: missed ? Theme.of(ctx).colorScheme.error : null,
                  ),
                  title: Text(
                    names[chat] ?? '$chat',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      DateFormat.yMd().add_jm().format(
                        DateTime.fromMillisecondsSinceEpoch(
                          (m.integer('date') ?? 0) * 1000,
                        ),
                      ),
                      if (duration > 0)
                        '${duration ~/ 60}:${(duration % 60).toString().padLeft(2, "0")}',
                    ].join(' · '),
                  ),
                  trailing: Icon(
                    c?['is_video'] == true
                        ? Icons.videocam_outlined
                        : Icons.phone_outlined,
                  ),
                  onTap: () {
                    if (active) {
                      NavoRouter.openChat(
                        context,
                        NavoChatTarget(
                          chatId: chat,
                          title: names[chat] ?? '',
                          messageId: e.key.$2,
                        ),
                      );
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
