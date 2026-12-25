import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/navo_router.dart';
import '../../components/app_icons.dart';
import '../../components/auto_pagination_trigger.dart';
import '../../components/modern_ui.dart';
import '../../components/navo_feedback.dart';
import '../../components/photo_avatar.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/saved_topic_index.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../tdlib/telegram_entity_store.dart';

/// Saved Messages groups forwards by source. Individual profiles open the
/// matching topic directly, without mixing source and saved message IDs.
class SavedMessagesTab extends StatefulWidget {
  const SavedMessagesTab({super.key, this.sourceChatId, this.onJump});
  final int? sourceChatId;
  final ValueChanged<int>? onJump;

  @override
  State<SavedMessagesTab> createState() => _SavedMessagesTabState();
}

class _SavedMessagesTabState extends State<SavedMessagesTab> {
  final td = TdClient.shared;
  late final int client = td.requestClientId;
  late final int slot = td.activeSlot;
  late final SavedTopicIndex index = td.savedTopics(client);
  bool get current => mounted && td.isClientActiveForSlot(slot, client);
  StreamSubscription<Map<String, dynamic>>? updates;
  SavedTopic? selected;
  final messages = <int, ChatMessage>{};
  int cursor = 0;
  bool loading = false, failed = false, more = true;
  int revision = 0;

  @override
  void initState() {
    super.initState();
    final source = widget.sourceChatId;
    if (source != null) {
      selected = index.fromChat(source);
      if (selected != null) unawaited(load());
    }
    updates = td.subscribe(types: const {'updateSavedMessagesTopic'}).listen((
      _,
    ) {
      if (!current) return;
      final source = widget.sourceChatId;
      if (source != null) {
        final next = index.fromChat(source);
        if (next?.id != selected?.id) select(next);
      } else if (selected == null) {
        setState(() {});
      } else if (!index.contains(selected!.id)) {
        select(null);
      }
    });
  }

  @override
  void didUpdateWidget(SavedMessagesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sourceChatId != oldWidget.sourceChatId && current) {
      final source = widget.sourceChatId;
      select(source == null ? null : index.fromChat(source));
    }
  }

  @override
  void dispose() {
    updates?.cancel();
    super.dispose();
  }

  void select(SavedTopic? topic) {
    setState(() {
      revision++;
      selected = topic;
      messages.clear();
      cursor = 0;
      loading = failed = false;
      more = true;
    });
    if (topic != null) unawaited(load());
  }

  Future<void> load() async {
    if (!current || loading) return;
    final generation = revision;
    final topic = selected;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      if (topic == null) {
        await td.loadSavedTopics(client);
      } else {
        final page = await td.queryTo({
          '@type': 'getSavedMessagesTopicHistory',
          'saved_messages_topic_id': topic.id,
          'from_message_id': cursor,
          'offset': 0,
          'limit': 50,
        }, client);
        if (!current || revision != generation) return;
        final rows = page.objects('messages') ?? const [];
        for (final raw in rows) {
          final message = TDParse.message(raw);
          if (message != null && message.id > 0) messages[message.id] = message;
        }
        final next = rows.lastOrNull?.int64('id') ?? 0;
        more = next > 0 && (cursor == 0 || next < cursor);
        cursor = next;
      }
    } catch (_) {
      if (current && revision == generation) failed = true;
    } finally {
      if (current && revision == generation) setState(() => loading = false);
    }
  }

  void jump(ChatMessage message) {
    if (!current) return;
    if (widget.onJump != null) {
      widget.onJump!(message.id);
      return;
    }
    final chat = message.chatId;
    if (chat == null || chat <= 0) return;
    NavoRouter.openChatById(
      context,
      chatId: chat,
      title: AppStrings.t(AppStringKeys.savedMessagesTitle),
      messageId: message.id,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!current || (widget.sourceChatId != null && selected == null)) {
      return const SizedBox.shrink();
    }
    final browsing = selected == null;
    final topics = browsing ? index.ordered : const <SavedTopic>[];
    final rows = messages.values.toList(growable: false);
    final count = browsing ? topics.length : rows.length;
    final back = widget.sourceChatId == null && !browsing;
    final hasMore = browsing ? !index.exhausted : more;
    return Column(
      children: [
        if (back)
          ListTile(
            leading: const BackButtonIcon(),
            title: Text(AppStrings.t(AppStringKeys.chatsSearchSectionChats)),
            onTap: () => select(null),
          ),
        Expanded(
          child: count == 0 && loading
              ? const Center(child: NavoBusyIndicator())
              : count == 0 && !hasMore
              ? const EmptyState(
                  title: AppStringKeys.sharedMediaEmpty,
                  icon: HeroAppIcons.star,
                  compact: true,
                )
              : ListView.builder(
                  key: ValueKey(selected?.id),
                  primary: true,
                  padding: EdgeInsets.zero,
                  itemCount: count + (hasMore || failed ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == count) {
                      return AutoPaginationTrigger(
                        hasMore: hasMore,
                        loading: loading,
                        failed: failed,
                        pageKey: browsing ? count : cursor,
                        onLoadMore: load,
                        onRetry: load,
                      );
                    }
                    if (browsing) {
                      final topic = topics[i];
                      return _SavedSource(
                        key: ValueKey(topic.id),
                        topic: topic,
                        onTap: () => select(topic),
                      );
                    }
                    final m = rows[i];
                    return ListTile(
                      title: Text(
                        m.text.isNotEmpty
                            ? m.text
                            : m.captionText.isNotEmpty
                            ? m.captionText
                            : AppStrings.t(AppStringKeys.peerProfileTabMedia),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        MaterialLocalizations.of(context).formatMediumDate(
                          DateTime.fromMillisecondsSinceEpoch(m.date * 1000),
                        ),
                      ),
                      onTap: () => jump(m),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SavedSource extends StatefulWidget {
  const _SavedSource({super.key, required this.topic, required this.onTap});
  final SavedTopic topic;
  final VoidCallback onTap;
  @override
  State<_SavedSource> createState() => _SavedSourceState();
}

class _SavedSourceState extends State<_SavedSource> {
  late final chat = widget.topic.chatId == null
      ? null
      : TelegramEntityStore.shared.getChat(widget.topic.chatId!);

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: chat,
    builder: (context, snapshot) {
      final title =
          snapshot.data?.str('title') ??
          AppStrings.t(
            widget.topic.notes
                ? AppStringKeys.savedMessagesTitle
                : widget.topic.chatId == null
                ? AppStringKeys.giftAnonymousSender
                : AppStringKeys.chatInfoTitle,
          );
      return ListTile(
        leading: PhotoAvatar(
          title: title,
          photo: TDParse.smallPhoto(snapshot.data?.obj('photo')),
        ),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: widget.onTap,
      );
    },
  );
}
