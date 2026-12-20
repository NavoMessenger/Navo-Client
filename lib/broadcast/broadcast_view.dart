import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app/navo_router.dart';
import '../chat/telegram_rich_text.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/chat_folder_payload.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import 'broadcast_chat_pager.dart';
import 'broadcast_controller.dart';
import 'broadcast_draft_saver.dart';
import 'broadcast_gateway.dart';
import 'broadcast_models.dart';
import 'broadcast_runtime.dart';
import 'broadcast_selection.dart';
import 'broadcast_store.dart';
import 'broadcast_submission_prompt.dart';

String bt(String key) => AppStrings.t('broadcast$key');
String _recipientLabel(BroadcastRecipientState state) => bt(
  state == BroadcastRecipientState.uncertain ? 'UncertainState' : state.name,
);
String broadcastReason(String reason) {
  if (reason.isEmpty) return '';
  final translated = bt(reason);
  return translated == 'broadcast$reason' ? reason : translated;
}

Future<T?> _push<T>(BuildContext context, Widget page) =>
    NavoRouter.pushPage<T>(context, page);
void _error(BuildContext context, Object error) => showToast(
  context,
  broadcastReason(error is BroadcastError ? error.reason : 'operationFailed'),
);
Future<String?> _name(BuildContext context, String value) async {
  final text = TextEditingController(text: value);
  final result = await showGlassDialog<String>(
    context: context,
    title: bt('Name'),
    content: _BroadcastField(controller: text, autofocus: true, maxLength: 100),
    actions: (c) => [
      glassDialogAction(label: bt('Cancel'), onTap: () => Navigator.pop(c)),
      glassDialogAction(
        label: bt('Save'),
        emphasized: true,
        onTap: () {
          if (text.text.trim().isNotEmpty) Navigator.pop(c, text.text.trim());
        },
      ),
    ],
  );
  // Dialog route may animate after the future resolves.
  Future<void>.delayed(const Duration(seconds: 1), text.dispose);
  return result;
}

Widget _page(String title, Widget body, {List<Widget> actions = const []}) =>
    Builder(
      builder: (context) => NavoGlassScaffold(
        backgroundColor: opaqueSurfaceColor(context),
        body: Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              NavHeader(
                title: title,
                trailing: actions.isEmpty
                    ? null
                    : Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
Widget _photo(String? path) => path == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Image.file(
          File(path),
          height: 180,
          cacheHeight: 360,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => Text(bt('photoMissing')),
        ),
      );
Widget _formatted(Map<String, dynamic>? text) {
  if (text == null) return const SizedBox.shrink();
  return TelegramRichText(
    text: text['text'] as String? ?? '',
    entities: (text['entities'] as List? ?? []).map((raw) {
      final e = TdBroadcastGateway.object(raw),
          type = TdBroadcastGateway.object((raw as Map)['type']);
      return MessageTextEntity(
        offset: e['offset'] as int,
        length: e['length'] as int,
        type: type['@type'] as String,
        url: type['url'] as String?,
        language: type['language'] as String?,
      );
    }).toList(),
  );
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.onPressed, required this.child})
    : icon = null;
  const _PrimaryButton.icon({
    required this.onPressed,
    required this.icon,
    required Widget label,
  }) : child = label;
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  @override
  Widget build(BuildContext context) => NavoGlassButton(
    onPressed: onPressed,
    prominent: true,
    label: child is Text ? (child as Text).data : null,
    icon: icon,
    child: child is Text ? null : child,
  );
}

class _TextButton extends StatelessWidget {
  const _TextButton({required this.onPressed, required this.child})
    : icon = null;
  const _TextButton.icon({
    required this.onPressed,
    required this.icon,
    required Widget label,
  }) : child = label;
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  @override
  Widget build(BuildContext context) => NavoGlassButton(
    onPressed: onPressed,
    height: 40,
    label: child is Text ? (child as Text).data : null,
    icon: icon,
    child: child is Text ? null : child,
  );
}

class _BroadcastCard extends StatelessWidget {
  const _BroadcastCard({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => NavoGlassCard(
    padding: const EdgeInsets.all(8),
    margin: const EdgeInsets.only(bottom: 8),
    child: child,
  );
}

class _BroadcastField extends StatelessWidget {
  const _BroadcastField({
    this.controller,
    this.decoration = const InputDecoration(),
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.onChanged,
    this.autofocus = false,
    this.enabled = true,
  });
  final TextEditingController? controller;
  final InputDecoration decoration;
  final int? minLines, maxLength;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final bool autofocus, enabled;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (decoration.labelText != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              decoration.labelText!,
              style: AppTextStyle.caption(context.colors.textSecondary),
            ),
          ),
        NavoGlassTextField(
          controller: controller,
          placeholder: decoration.hintText,
          onChanged: onChanged,
          minLines: minLines,
          maxLines: maxLines,
          maxLength: maxLength,
          autofocus: autofocus,
          enabled: enabled,
        ),
        if (decoration.helperText != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              decoration.helperText!,
              style: AppTextStyle.caption(context.colors.textSecondary),
            ),
          ),
      ],
    ),
  );
}

Widget _accountAvatar(int slot, int userId, String title, double size) {
  final client = TdClient.shared.clientId(slot);
  final user = client == null || TdClient.shared.activeSlot != slot
      ? null
      : TdClient.shared.cachedRead({
          '@type': 'getUser',
          'user_id': userId,
        }, clientId: client);
  final profile = user?['id'] == userId
      ? (user?['profile_photo'] as Map<String, dynamic>?)
      : null;
  return PhotoAvatar(
    title: title,
    size: size,
    photo: TDParse.smallPhoto(profile),
  );
}

Widget _avatar(Map<String, dynamic> chat, BroadcastKind kind) {
  final small = TdBroadcastGateway.object(
    TdBroadcastGateway.object(chat['photo'])['small'],
  );
  final local = TdBroadcastGateway.object(small['local']);
  final id = TdBroadcastGateway.number(small['id']);
  return PhotoAvatar(
    title: chat['title'] as String? ?? '',
    size: 40,
    square: kind != BroadcastKind.private,
    photo: id == 0
        ? null
        : TdFileRef(
            id: id,
            localPath: local['path'] as String?,
            localIsCompleted: local['is_downloading_completed'] == true,
          ),
  );
}

class _RecipientCard extends StatefulWidget {
  const _RecipientCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.photo,
    required this.text,
    this.actions = const [],
    this.extra = const [],
  });
  final String title, subtitle;
  final String? photo;
  final Map<String, dynamic>? text;
  final List<Widget> actions, extra;
  @override
  State<_RecipientCard> createState() => _RecipientCardState();
}

class _RecipientCardState extends State<_RecipientCard> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) => _BroadcastCard(
    child: ExpansionTile(
      title: Text(widget.title),
      subtitle: widget.subtitle.isEmpty ? null : Text(widget.subtitle),
      onExpansionChanged: (v) => setState(() => expanded = v),
      childrenPadding: const EdgeInsets.all(12),
      children: expanded
          ? [
              _photo(widget.photo),
              _formatted(widget.text),
              ...widget.extra,
              Wrap(spacing: 8, runSpacing: 8, children: widget.actions),
            ]
          : const [],
    ),
  );
}

Widget _statusChip(
  BuildContext context,
  String label, {
  bool selected = false,
  VoidCallback? onTap,
}) => NavoChoiceChip(
  label: label,
  selected: selected,
  onSelected: (_) => onTap?.call(),
);

class BroadcastView extends StatefulWidget {
  const BroadcastView({super.key});
  @override
  State<BroadcastView> createState() => _BroadcastViewState();
}

class _BroadcastViewState extends State<BroadcastView> {
  final runtime = BroadcastRuntime.shared;
  BroadcastController? controller;
  int? slot, owner;
  String account = '', failure = '';
  String? selected;
  bool _inlineDetails = false;
  BroadcastTaskState? filter;
  List<BroadcastTaskSummary> summaries = [];
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await runtime.initialize();
      final captured = TdClient.shared.activeSlot;
      final me = await runtime.gateway.query(captured, {'@type': 'getMe'});
      if (!mounted) return;
      if (TdClient.shared.activeSlot != captured) {
        throw BroadcastError('accountChanged');
      }
      controller = runtime.controller!;
      slot = captured;
      owner = TdBroadcastGateway.number(me['id']);
      account = '${me['first_name'] ?? ''} ${me['last_name'] ?? ''}'.trim();
      controller!.addListener(_changed);
      _changed();
    } catch (e) {
      if (mounted) {
        setState(
          () => failure = broadcastReason(
            e is BroadcastError ? e.reason : 'operationFailed',
          ),
        );
      }
    }
  }

  void _changed() {
    if (mounted) {
      setState(() => summaries = controller!.store.summaries(slot!, owner!));
    }
  }

  @override
  void dispose() {
    controller?.removeListener(_changed);
    super.dispose();
  }

  Future<void> _edit(BroadcastTask? draft) async {
    try {
      final task =
          draft ??
          controller!.create(
            slot: slot!,
            userId: owner!,
            accountName: account,
            kind: BroadcastKind.private,
          );
      final started = await _push<String>(
        context,
        BroadcastEditor(controller: controller!, task: task),
      );
      if (!mounted) return;
      _changed();
      if (started != null) {
        await _push<void>(
          context,
          BroadcastDetail(controller: controller!, id: started),
        );
      }
    } catch (e) {
      if (mounted) _error(context, e);
    }
  }

  Widget _header() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NavoGlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _accountAvatar(slot!, owner!, account, 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bt('Account'),
                        style: AppTextStyle.caption(
                          context.colors.textSecondary,
                        ),
                      ),
                      Text(
                        account,
                        style: AppTextStyle.body(context.colors.textPrimary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: _PrimaryButton.icon(
                onPressed: () => _edit(null),
                icon: const Icon(NavoGlyph.plus),
                label: Text(bt('New')),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              bt('LocalNotice'),
              style: AppTextStyle.caption(context.colors.textSecondary),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _TextButton.icon(
            onPressed: () => _push<void>(
              context,
              BroadcastLibrary(
                controller: controller!,
                slot: slot!,
                owner: owner!,
                templates: false,
              ),
            ),
            icon: const Icon(NavoGlyph.users),
            label: Text(bt('Lists')),
          ),
          _TextButton.icon(
            onPressed: () => _push<void>(
              context,
              BroadcastLibrary(
                controller: controller!,
                slot: slot!,
                owner: owner!,
                templates: true,
              ),
            ),
            icon: const Icon(Icons.description_outlined),
            label: Text(bt('Templates')),
          ),
        ],
      ),
      const SizedBox(height: 20),
      Text(bt('Tasks'), style: AppTextStyle.body(context.colors.textPrimary)),
      const SizedBox(height: 8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _statusChip(
              context,
              bt('All'),
              selected: filter == null,
              onTap: () => setState(() => filter = null),
            ),
            ...BroadcastTaskState.values.map(
              (s) => Padding(
                padding: const EdgeInsets.only(left: 6),
                child: _statusChip(
                  context,
                  bt(s.name),
                  selected: filter == s,
                  onTap: () => setState(() => filter = s),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
    ],
  );
  @override
  Widget build(BuildContext context) {
    if (failure.isNotEmpty) {
      return _page(bt('Title'), Center(child: Text(failure)));
    }
    if (controller == null) {
      return _page(bt('Title'), const Center(child: NavoBusyIndicator()));
    }
    if (TdClient.shared.activeSlot != slot) {
      return _page(bt('Title'), Center(child: Text(bt('accountChanged'))));
    }
    final tasks =
        summaries
            .where((s) => filter == null || s.task.state == filter)
            .toList()
          ..sort((a, b) => b.task.createdAt.compareTo(a.task.createdAt));
    final list = ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: tasks.length + 2,
      itemBuilder: (c, i) {
        if (i == 0) return _header();
        if (i == tasks.length + 1) {
          return tasks.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(bt('Empty')),
                )
              : const SizedBox(height: 16);
        }
        final summary = tasks[i - 1], t = summary.task;
        return _BroadcastCard(
          key: ValueKey(t.id),
          child: Column(
            children: [
              NavoGlassListTile(
                leading: Icon(
                  t.kind == BroadcastKind.private
                      ? NavoGlyph.circleUser
                      : t.kind == BroadcastKind.group
                      ? NavoGlyph.users
                      : Icons.campaign_outlined,
                  color: context.colors.action,
                ),
                title: Text(t.title.isEmpty ? bt('Untitled') : t.title),
                subtitle: Text(
                  '${bt(t.kind.name)} · ${bt(t.state.name)} · ${summary.total}',
                ),
                trailing: Icon(NavoGlyph.next(context)),
                onTap: () {
                  if (t.state == BroadcastTaskState.draft) {
                    unawaited(_edit(controller!.store.task(t.id)));
                  } else if (_inlineDetails) {
                    setState(() => selected = t.id);
                  } else {
                    unawaited(
                      _push<void>(
                        context,
                        BroadcastDetail(controller: controller!, id: t.id),
                      ),
                    );
                  }
                },
              ),
              if (t.state != BroadcastTaskState.draft && summary.total > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(
                        value: summary.settled / summary.total,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${bt('sent')}: ${summary.sent} / ${summary.total}',
                        style: AppTextStyle.caption(
                          context.colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
    return _page(
      bt('Title'),
      LayoutBuilder(
        builder: (c, box) {
          _inlineDetails = box.maxWidth >= 900;
          if (!_inlineDetails || selected == null) return list;
          return Row(
            children: [
              SizedBox(width: 350, child: list),
              const VerticalDivider(width: 1),
              Expanded(
                child: BroadcastDetail(
                  controller: controller!,
                  id: selected!,
                  embedded: true,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class BroadcastTargetPicker extends StatefulWidget {
  const BroadcastTargetPicker({
    super.key,
    required this.slot,
    required this.kind,
    required this.initial,
    this.gateway,
    this.folders,
    this.onChangeKind,
  });
  final VoidCallback? onChangeKind;
  final TdBroadcastGateway? gateway;
  final List<Map<String, dynamic>>? folders;
  final int slot;
  final BroadcastKind kind;
  final List<BroadcastTarget> initial;
  @override
  State<BroadcastTargetPicker> createState() => _BroadcastTargetPickerState();
}

class _BroadcastTargetPickerState extends State<BroadcastTargetPicker> {
  late final gateway = widget.gateway ?? BroadcastRuntime.shared.gateway;
  late final selection = BroadcastSelection(widget.initial);
  late final _capturedClient = widget.gateway == null
      ? TdClient.shared.clientId(widget.slot)
      : null;
  late final pager = BroadcastChatPager(
    kind: widget.kind,
    isCurrent: () =>
        mounted &&
        (widget.gateway != null ||
            (TdClient.shared.activeSlot == widget.slot &&
                TdClient.shared.clientId(widget.slot) == _capturedClient)),
    query: (request) => gateway.browse(widget.slot, request),
  );
  String search = '';
  int? folder;
  final _topicsLoading = <int>{};
  @override
  void initState() {
    super.initState();
    selection.addListener(_changed);
    pager.addListener(_loaded);
    for (final t in widget.initial) {
      if (widget.kind != BroadcastKind.group || t.topicId != 0) {
        selection.metadata(t.chatId, forum: t.topicId != 0);
      }
    }
    unawaited(pager.load());
    if (widget.kind == BroadcastKind.group) unawaited(_resolveInitial());
  }

  Future<void> _resolveInitial() async {
    var next = 0;
    final items = widget.initial.where((t) => t.topicId == 0).toList();
    Future<void> worker() async {
      while (mounted && next < items.length) {
        await _metadata(items[next++]);
      }
    }

    await Future.wait(List.generate(4, (_) => worker()));
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _loaded() {
    selection.metadataBatch(pager.rows);
    _changed();
  }

  @override
  void dispose() {
    selection.removeListener(_changed);
    pager.removeListener(_loaded);
    selection.dispose();
    pager.dispose();
    super.dispose();
  }

  BroadcastTarget _target(Map<String, dynamic> c) => BroadcastTarget(
    chatId: TdBroadcastGateway.number(c['id']),
    title: c['title'] as String? ?? '',
  );
  Future<void> _metadata(BroadcastTarget t) async {
    try {
      final chat = await pager.read({'@type': 'getChat', 'chat_id': t.chatId});
      if (!pager.isCurrent()) return;
      final type = TdBroadcastGateway.object(chat['type']);
      var forum = false;
      if (type['@type'] == 'chatTypeSupergroup') {
        final group = await pager.read({
          '@type': 'getSupergroup',
          'supergroup_id': type['supergroup_id'],
        }, source: (r) => gateway.query(widget.slot, r));
        forum = group['is_forum'] == true;
      }
      if (pager.isCurrent()) {
        pager.rememberForum(t.chatId, forum);
        selection.metadata(t.chatId, forum: forum);
      }
    } catch (_) {
      if (pager.isCurrent()) {
        selection.metadata(t.chatId, forum: false, failed: true);
      }
    }
  }

  Future<void> _topic(BroadcastTarget t) async {
    if (!_topicsLoading.add(t.chatId)) return;
    _changed();
    try {
      if (selection.unresolved(t.chatId)) await _metadata(t);
      if (!pager.isCurrent() || selection.unresolved(t.chatId)) return;
      if (!selection.needsTopic(t.chatId) &&
          selection.target(t.chatId)?.topicId == 0) {
        return;
      }
      final topics = await gateway.topics(widget.slot, t.chatId);
      if (!mounted || !pager.isCurrent()) return;
      final choice = await showGlassSheet<Map<String, dynamic>>(
        context: context,
        scrollMode: OverlayScrollMode.content,
        builder: (c) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(c).height * 0.65,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '${bt('selectTopic')} · ${t.title}',
                    style: AppTextStyle.body(c.colors.textPrimary),
                  ),
                ),
                Expanded(
                  child: topics.isEmpty
                      ? Center(child: Text(bt('Empty')))
                      : ListView.builder(
                          itemCount: topics.length,
                          itemBuilder: (_, i) => NavoGlassListTile(
                            title: Text(topics[i]['name'] as String? ?? ''),
                            onTap: () => Navigator.pop(c, topics[i]),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      );
      if (choice != null && pager.isCurrent()) {
        selection.setTopic(
          t.chatId,
          TdBroadcastGateway.number(
            choice['forum_topic_id'] ?? choice['message_thread_id'],
          ),
          choice['name'] as String? ?? '',
        );
      }
    } catch (e) {
      if (mounted) _error(context, e);
    } finally {
      _topicsLoading.remove(t.chatId);
      _changed();
    }
  }

  Future<void> _pendingTopics() async {
    await showGlassSheet<void>(
      context: context,
      scrollMode: OverlayScrollMode.content,
      builder: (c) => ListenableBuilder(
        listenable: selection,
        builder: (_, _) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(c).height * 0.65,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(bt('CompleteTopics')),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: selection.pending.length,
                    itemBuilder: (_, i) {
                      final t = selection.pending[i];
                      return NavoGlassListTile(
                        title: Text(t.title),
                        subtitle: Text(
                          bt(
                            selection.unresolved(t.chatId)
                                ? 'MetadataFailed'
                                : 'selectTopic',
                          ),
                        ),
                        trailing: NavoGlassIconButton(
                          icon: const Icon(NavoGlyph.xmark),
                          onPressed: () => selection.toggle(t),
                        ),
                        onTap: () => _topic(t),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: _PrimaryButton(
                    onPressed: () => Navigator.pop(c),
                    child: Text(bt('Confirm')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.folders == null
        ? TdClient.shared.latestChatFoldersUpdate
        : null;
    final folders =
        widget.folders ??
        ((raw?['chat_folders'] ?? raw?['chat_folder_infos']) as List? ?? [])
            .map(TdBroadcastGateway.object)
            .toList();
    final visible = pager.rows
        .where(
          (c) => '${c['title']}'.toLowerCase().contains(search.toLowerCase()),
        )
        .toList();
    final scope = visible.map(_target).toList();
    return _page(
      bt('Targets'),
      Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    bt(widget.kind.name),
                    style: AppTextStyle.body(context.colors.textPrimary),
                  ),
                ),
                if (widget.onChangeKind != null)
                  _TextButton(
                    onPressed: () {
                      widget.onChangeKind!();
                      Navigator.pop(context);
                    },
                    child: Text(bt('ChangeType')),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: NavoGlassSearchBar(
              placeholder: bt('Search'),
              onChanged: (v) => setState(() => search = v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButton<int?>(
                    hint: Text(bt('MainChats')),
                    isExpanded: true,
                    value: folder,
                    items: [
                      DropdownMenuItem(child: Text(bt('MainChats'))),
                      DropdownMenuItem(value: -1, child: Text(bt('Archive'))),
                      ...folders.map((f) {
                        final id = TdBroadcastGateway.number(
                          f['id'] ?? f['chat_folder_id'],
                        );
                        final title = chatFolderDisplayTitle(f);
                        return DropdownMenuItem(
                          value: id,
                          child: Text(title.isEmpty ? '#$id' : title),
                        );
                      }),
                    ],
                    onChanged: (v) {
                      setState(() => folder = v);
                      unawaited(pager.load(folderId: v));
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Text('${bt('Selected')}: ${selection.count}'),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                _TextButton(
                  onPressed: scope.isEmpty
                      ? null
                      : () => selection.selectAll(scope),
                  child: Text(bt('SelectAll')),
                ),
                _TextButton(
                  onPressed: scope.isEmpty
                      ? null
                      : () => selection.invert(scope),
                  child: Text(bt('Invert')),
                ),
                _TextButton(
                  onPressed: scope.isEmpty
                      ? null
                      : () => selection.clearScope(scope),
                  child: Text(bt('ClearScope')),
                ),
                _TextButton(
                  onPressed: selection.count == 0 ? null : selection.clear,
                  child: Text(bt('ClearAll')),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              '${bt('ScopeCount')}: ${visible.length} · ${bt('PendingTopics')}: ${selection.pending.length}',
              style: AppTextStyle.caption(context.colors.textSecondary),
            ),
          ),
          if (selection.pending.isNotEmpty)
            _TextButton(
              onPressed: _pendingTopics,
              child: Text(bt('CompleteTopics')),
            ),
          if (pager.loading) const LinearProgressIndicator(),
          if (pager.failure.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(broadcastReason(pager.failure)),
            ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: visible.length + 1,
              itemBuilder: (c, i) {
                if (i == visible.length) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        if (visible.isEmpty &&
                            !pager.loading &&
                            pager.failure.isEmpty) ...[
                          Text(
                            bt('NoMatchingTargets'),
                            style: AppTextStyle.body(
                              context.colors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            bt('${widget.kind.name}TargetHint'),
                            textAlign: TextAlign.center,
                            style: AppTextStyle.caption(
                              context.colors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (pager.exhausted)
                          Text(bt('LoadedAll'))
                        else
                          _TextButton(
                            onPressed: pager.loading
                                ? null
                                : () =>
                                      pager.load(folderId: folder, more: true),
                            child: Text(bt('LoadMore')),
                          ),
                      ],
                    ),
                  );
                }
                final chat = visible[i],
                    t = _target(chat),
                    selected = selection.contains(t.chatId);
                final pending =
                    selection.needsTopic(t.chatId) ||
                    selection.unresolved(t.chatId);
                final status = selected
                    ? (pending
                          ? bt('selectTopic')
                          : selection.target(t.chatId)!.topicTitle)
                    : '';
                return _BroadcastCard(
                  key: ValueKey(t.chatId),
                  child: Row(
                    children: [
                      Expanded(
                        child: NavoGlassListTile(
                          leading: _avatar(chat, widget.kind),
                          title: Text(t.title),
                          subtitle: status.isEmpty ? null : Text(status),
                          onTap: () {
                            selection.toggle(t);
                            if (selection.contains(t.chatId) &&
                                selection.needsTopic(t.chatId)) {
                              unawaited(_topic(t));
                            }
                          },
                        ),
                      ),
                      if (selected &&
                          (chat['broadcast_is_forum'] == true || pending))
                        NavoGlassIconButton(
                          icon: const Icon(Icons.forum_outlined),
                          tooltip: bt('selectTopic'),
                          onPressed: _topicsLoading.contains(t.chatId)
                              ? null
                              : () => _topic(t),
                        ),
                      Checkbox(
                        value: selected,
                        onChanged: (_) {
                          selection.toggle(t);
                          if (selection.contains(t.chatId) &&
                              selection.needsTopic(t.chatId)) {
                            unawaited(_topic(t));
                          }
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          NavoGlassToolbar(
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('${bt('Selected')}: ${selection.count}'),
                    ),
                    Flexible(
                      child: _PrimaryButton(
                        onPressed: selection.canConfirm
                            ? () {
                                if (pager.isCurrent()) {
                                  Navigator.pop(context, selection.targets);
                                }
                              }
                            : null,
                        child: Text(bt('Confirm')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BroadcastEditor extends StatefulWidget {
  const BroadcastEditor({
    super.key,
    required this.controller,
    required this.task,
  });
  final BroadcastController controller;
  final BroadcastTask task;
  @override
  State<BroadcastEditor> createState() => _BroadcastEditorState();
}

class _BroadcastEditorState extends State<BroadcastEditor>
    with WidgetsBindingObserver {
  late final draftSaver = BroadcastDraftSaver(_persistDraft);
  final submissionPrompt = BroadcastSubmissionPrompt();
  Set<int> recent = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) draftSaver.flush();
  }

  late BroadcastTask task = widget.task.clone();
  late final title = TextEditingController(text: task.title);
  late final source = TextEditingController(text: task.source);
  late final fallback = TextEditingController(
    text: task.fallback.isEmpty ? bt('DefaultName') : task.fallback,
  );
  BroadcastTask? prepared;
  var step = 0;
  bool busy = false, acknowledge = false;
  void _save() {
    task.title = title.text;
    task.source = source.text;
    task.fallback = fallback.text;
    prepared = null;
    acknowledge = false;
    draftSaver.schedule();
  }

  void _persistDraft() {
    if (widget.controller.store.task(task.id)?.state !=
        BroadcastTaskState.draft) {
      return;
    }
    try {
      widget.controller.saveDraft(task);
    } catch (e) {
      if (mounted) _error(context, e);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    draftSaver.close();
    title.dispose();
    source.dispose();
    fallback.dispose();
    super.dispose();
  }

  Future<void> _action(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) _error(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pick() async {
    draftSaver.flush();
    var changeKind = false;
    final result = await _push<List<BroadcastTarget>>(
      context,
      BroadcastTargetPicker(
        slot: task.slot,
        kind: task.kind,
        initial: task.recipients.map((r) => r.target).toList(),
        onChangeKind: () => changeKind = true,
      ),
    );
    if (!mounted) return;
    if (changeKind) {
      setState(() {
        step = 0;
        prepared = null;
      });
    } else if (result != null) {
      setState(() {
        task.recipients = result.map(BroadcastRecipient.new).toList();
        _save();
      });
    }
  }

  Future<void> _photoPick() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.image);
    if (picked?.files.single.path == null || !mounted) return;
    setState(() {
      task.photo = widget.controller.store.importPhoto(
        picked!.files.single.path!,
      );
      _save();
    });
  }

  Future<void> _useList() async {
    final records = widget.controller.store
        .records(task.slot, task.userId, 'list')
        .where((r) => r['kind'] == task.kind.name)
        .toList();
    final value = await _choose(context, records);
    if (value != null && mounted) {
      setState(() {
        task.recipients = (value['targets'] as List)
            .map(
              (t) => BroadcastRecipient(
                BroadcastTarget.fromJson(TdBroadcastGateway.object(t)),
              ),
            )
            .toList();
        _save();
      });
    }
  }

  Future<void> _saveList() async {
    if (task.recipients.isEmpty) return;
    final name = await _name(context, task.title);
    if (name == null) return;
    final id = broadcastId();
    widget.controller.store.saveRecord(id, task.slot, task.userId, 'list', {
      'id': id,
      'name': name,
      'kind': task.kind.name,
      'targets': task.recipients.map((r) => r.target.toJson()).toList(),
    });
    widget.controller.changed();
  }

  Future<void> _useTemplate() async {
    final value = await _choose(
      context,
      widget.controller.store.records(task.slot, task.userId, 'template'),
    );
    if (value != null && mounted) {
      setState(() {
        source.text = value['source'] as String;
        task.markdown = value['markdown'] == true;
        fallback.text = value['fallback'] as String;
        task.photo = value['photo'] as String?;
        _save();
      });
    }
  }

  Future<void> _saveTemplate() async {
    final name = await _name(context, task.title);
    if (name == null) return;
    final id = broadcastId();
    widget.controller.store.saveRecord(id, task.slot, task.userId, 'template', {
      'id': id,
      'name': name,
      'source': source.text,
      'markdown': task.markdown,
      'fallback': fallback.text,
      'photo': task.photo,
    });
    widget.controller.changed();
  }

  Future<void> _next() => _action(() async {
    _save();
    draftSaver.flush();
    if (step == 2) {
      prepared = await widget.controller.prepare(task);
      recent = widget.controller.store.recentChatIds(
        task.slot,
        task.userId,
        DateTime.now(),
      );
    }
    if (mounted) setState(() => step++);
  });
  Widget _content() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _BroadcastField(
        controller: title,
        enabled: !busy,
        decoration: InputDecoration(labelText: bt('TaskName')),
        onChanged: (_) => _save(),
        maxLength: 100,
      ),
      _BroadcastField(
        controller: source,
        enabled: !busy,
        minLines: 6,
        maxLines: 14,
        decoration: InputDecoration(
          labelText: bt('Message'),
          helperText: bt(task.markdown ? 'FormatHelp' : 'PlainHelp'),
        ),
        onChanged: (_) => _save(),
      ),
      NavoGlassSwitchTile(
        value: task.markdown,
        title: Text(bt('UseMarkdown')),
        onChanged: busy
            ? null
            : (v) => setState(() {
                task.markdown = v;
                _save();
              }),
      ),
      if (task.kind == BroadcastKind.private) ...[
        _TextButton(
          onPressed: () {
            final selection = source.selection;
            final start = selection.isValid
                ? selection.start
                : source.text.length;
            final end = selection.isValid ? selection.end : start;
            source.text = source.text.replaceRange(start, end, '{{name}}');
            source.selection = TextSelection.collapsed(offset: start + 8);
            _save();
          },
          child: Text(bt('InsertName')),
        ),
        _BroadcastField(
          controller: fallback,
          enabled: !busy,
          decoration: InputDecoration(labelText: bt('Fallback')),
          onChanged: (_) => _save(),
        ),
      ],
      _photo(task.photo),
      Wrap(
        spacing: 8,
        children: [
          _TextButton.icon(
            onPressed: () => _action(_photoPick),
            icon: const Icon(NavoGlyph.image),
            label: Text(bt('Photo')),
          ),
          if (task.photo != null)
            _TextButton(
              onPressed: () => setState(() {
                task.photo = null;
                _save();
              }),
              child: Text(bt('RemovePhoto')),
            ),
          _TextButton(
            onPressed: () => _action(_useTemplate),
            child: Text(bt('UseTemplate')),
          ),
          _TextButton(
            onPressed: () => _action(_saveTemplate),
            child: Text(bt('SaveTemplate')),
          ),
        ],
      ),
    ],
  );
  Widget _preview() {
    final t = prepared;
    if (t == null) return Center(child: Text(bt('operationFailed')));
    final skipped = t.recipients
        .where((r) => r.state == BroadcastRecipientState.skipped)
        .length;
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: t.recipients.length + 2,
      itemBuilder: (c, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${bt('Valid')}: ${t.recipients.length - skipped} · ${bt('skipped')}: $skipped',
                ),
                Text(
                  bt('PreviewNotice'),
                  style: AppTextStyle.caption(c.colors.textSecondary),
                ),
              ],
            ),
          );
        }
        if (i == t.recipients.length + 1) {
          return Column(
            children: [
              if (skipped > 0)
                CheckboxListTile(
                  value: acknowledge,
                  onChanged: busy
                      ? null
                      : (v) => setState(() => acknowledge = v ?? false),
                  title: Text(bt('AcknowledgeSkipped')),
                ),
              Text(
                bt('SafetyNotice'),
                style: AppTextStyle.caption(c.colors.textSecondary),
              ),
            ],
          );
        }
        final index = i - 1, r = t.recipients[index];
        return _RecipientCard(
          key: ValueKey(r.target.key),
          title: r.target.title,
          subtitle: [
            r.target.topicTitle,
            broadcastReason(r.reason),
            if (recent.contains(r.target.chatId)) bt('Recent'),
          ].where((v) => v.isNotEmpty).join(' · '),
          photo: t.photo,
          text: r.text,
          actions: r.state == BroadcastRecipientState.pending
              ? [
                  _TextButton(
                    onPressed: busy
                        ? null
                        : () => _action(() async {
                            await widget.controller.testSend(t, index);
                            if (mounted) {
                              showToast(context, bt('TestSubmitted'));
                            }
                          }),
                    child: Text(bt('Test')),
                  ),
                  _TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            r.state = BroadcastRecipientState.skipped;
                            r.reason = 'manualExcluded';
                          }),
                    child: Text(bt('Exclude')),
                  ),
                ]
              : const [],
        );
      },
    );
  }

  Widget _targetsContent() => ListView.builder(
    padding: const EdgeInsets.all(16),
    itemCount: task.recipients.length + 1,
    itemBuilder: (c, i) {
      if (i == 0) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PrimaryButton.icon(
                onPressed: busy ? null : () => _action(_pick),
                icon: const Icon(NavoGlyph.personAdd),
                label: Text(bt('Targets')),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _TextButton(
                    onPressed: busy ? null : () => _action(_useList),
                    child: Text(bt('UseList')),
                  ),
                  _TextButton(
                    onPressed: busy ? null : () => _action(_saveList),
                    child: Text(bt('SaveList')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '${bt('Selected')}: ${task.recipients.length}',
                style: AppTextStyle.caption(c.colors.textSecondary),
              ),
            ],
          ),
        );
      }
      final r = task.recipients[i - 1];
      return _BroadcastCard(
        key: ValueKey(r.target.key),
        child: NavoGlassListTile(
          title: Text(r.target.title),
          subtitle: r.target.topicTitle.isEmpty
              ? null
              : Text(r.target.topicTitle),
          trailing: NavoGlassIconButton(
            icon: const Icon(NavoGlyph.xmark),
            tooltip: bt('Exclude'),
            onPressed: busy
                ? null
                : () => setState(() {
                    task.recipients.removeAt(i - 1);
                    _save();
                  }),
          ),
        ),
      );
    },
  );
  @override
  Widget build(BuildContext context) {
    final invalid =
        prepared?.recipients.any(
          (r) => r.state == BroadcastRecipientState.skipped,
        ) ??
        false;
    final canStart =
        !busy &&
        prepared != null &&
        (!invalid || acknowledge) &&
        prepared!.recipients.any(
          (r) => r.state == BroadcastRecipientState.pending,
        );
    return PopScope(
      onPopInvokedWithResult: (_, _) => draftSaver.flush(),
      child: _page(
        bt('New'),
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      _accountAvatar(
                        task.slot,
                        task.userId,
                        task.accountName,
                        32,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${task.accountName} · ${bt(task.kind.name)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption(
                            context.colors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: List.generate(
                      4,
                      (i) => Expanded(
                        child: Semantics(
                          selected: step == i,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Text(
                              bt(['Type', 'Targets', 'Message', 'Preview'][i]),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: AppTextStyle.caption(
                                i == step
                                    ? context.colors.action
                                    : context.colors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: (step + 1) / 4),
                ],
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: switch (step) {
                0 => ListView(
                  padding: const EdgeInsets.all(16),
                  children: BroadcastKind.values
                      .map(
                        (kind) => _BroadcastCard(
                          child: NavoGlassListTile(
                            leading: Icon(
                              kind == task.kind
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              color: kind == task.kind
                                  ? context.colors.action
                                  : context.colors.textSecondary,
                            ),
                            title: Text(bt(kind.name)),
                            onTap: busy
                                ? null
                                : () => setState(() {
                                    if (task.kind == kind) return;
                                    task.kind = kind;
                                    task.recipients.clear();
                                    _save();
                                  }),
                          ),
                        ),
                      )
                      .toList(),
                ),
                1 => _targetsContent(),
                2 => SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: _content(),
                ),
                _ => _preview(),
              },
            ),
            NavoGlassToolbar(
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: _TextButton(
                          onPressed: busy || step == 0
                              ? null
                              : () => setState(() {
                                  draftSaver.flush();
                                  step--;
                                  prepared = null;
                                }),
                          child: Text(bt('Back')),
                        ),
                      ),
                      SizedBox(
                        width: 52,
                        child: Text(
                          '${step + 1} / 4',
                          textAlign: TextAlign.center,
                          style: AppTextStyle.caption(
                            context.colors.textSecondary,
                          ),
                        ),
                      ),
                      Expanded(
                        child: _PrimaryButton(
                          onPressed: step < 3
                              ? (busy ? null : _next)
                              : (!canStart
                                    ? null
                                    : () => _action(() async {
                                        draftSaver.flush();
                                        await widget.controller.checkSubmission(
                                          prepared!,
                                        );
                                        if (!context.mounted ||
                                            !await submissionPrompt.confirm(
                                              context,
                                              BroadcastSubmitIntent.start,
                                            )) {
                                          return;
                                        }
                                        await widget.controller.start(
                                          prepared!,
                                        );
                                        if (context.mounted) {
                                          Navigator.pop(context, task.id);
                                        }
                                      })),
                          child: Text(
                            bt(
                              step < 2
                                  ? 'Next'
                                  : step == 2
                                  ? 'Preview'
                                  : 'Start',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          NavoGlassIconButton(
            icon: const Icon(NavoGlyph.ellipsis),
            tooltip: bt('More'),
            onPressed: busy
                ? null
                : () async {
                    final choice = await showGlassSheet<bool>(
                      context: context,
                      builder: (c) => SafeArea(
                        child: NavoGlassListTile(
                          leading: Icon(
                            NavoGlyph.trash,
                            color: Theme.of(c).colorScheme.error,
                          ),
                          title: Text(bt('Delete')),
                          onTap: () => Navigator.pop(c, true),
                        ),
                      ),
                    );
                    if (choice == true && context.mounted) {
                      draftSaver.flush();
                      widget.controller.delete(task.id);
                      Navigator.pop(context);
                    }
                  },
          ),
        ],
      ),
    );
  }
}

Future<Map<String, dynamic>?> _choose(
  BuildContext context,
  List<Map<String, dynamic>> records,
) => showGlassSheet<Map<String, dynamic>>(
  context: context,
  scrollMode: OverlayScrollMode.content,
  builder: (c) => SafeArea(
    child: records.isEmpty
        ? Padding(padding: const EdgeInsets.all(32), child: Text(bt('Empty')))
        : SizedBox(
            height: MediaQuery.sizeOf(c).height * 0.65,
            child: ListView.builder(
              itemCount: records.length,
              itemBuilder: (_, index) {
                final r = records[index];
                return NavoGlassListTile(
                  key: ValueKey(r['id']),
                  title: Text(r['name'] as String),
                  onTap: () => Navigator.pop(c, r),
                );
              },
            ),
          ),
  ),
);

class BroadcastDetail extends StatefulWidget {
  const BroadcastDetail({
    super.key,
    required this.controller,
    required this.id,
    this.embedded = false,
  });
  final BroadcastController controller;
  final String id;
  final bool embedded;
  @override
  State<BroadcastDetail> createState() => _BroadcastDetailState();
}

class _BroadcastDetailState extends State<BroadcastDetail> {
  bool busy = false;
  final submissionPrompt = BroadcastSubmissionPrompt();
  BroadcastRecipientState? recipientFilter;
  BroadcastTask? taskSnapshot;
  int? listeningSlot;
  void _listen() {
    widget.controller.taskChanges(widget.id).addListener(_changed);
    taskSnapshot = widget.controller.store.task(widget.id);
    final slot = listeningSlot = taskSnapshot?.slot;
    if (slot != null) {
      widget.controller.accountChanges(slot).addListener(_workerChanged);
    }
  }

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(BroadcastDetail old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller || old.id != widget.id) {
      old.controller.taskChanges(old.id).removeListener(_changed);
      final slot = listeningSlot;
      if (slot != null) {
        old.controller.accountChanges(slot).removeListener(_workerChanged);
      }
      _listen();
    }
  }

  void _workerChanged() {
    if (mounted) setState(() {});
  }

  void _changed() {
    if (mounted) {
      setState(() => taskSnapshot = widget.controller.store.task(widget.id));
    }
  }

  @override
  void dispose() {
    widget.controller.taskChanges(widget.id).removeListener(_changed);
    final slot = listeningSlot;
    if (slot != null) {
      widget.controller.accountChanges(slot).removeListener(_workerChanged);
    }
    super.dispose();
  }

  Future<void> _run(
    FutureOr<void> Function() action, {
    bool retry = false,
  }) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (retry) {
        final t = widget.controller.store.task(widget.id);
        if (t == null) return;
        await widget.controller.checkSubmission(t, retry: true);
        if (!mounted ||
            !await submissionPrompt.confirm(
              context,
              BroadcastSubmitIntent.retry,
            )) {
          return;
        }
      }
      await action();
    } catch (e) {
      if (mounted) _error(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = taskSnapshot;
    if (t == null) {
      return widget.embedded
          ? Center(child: Text(bt('Empty')))
          : _page(bt('Tasks'), Center(child: Text(bt('Empty'))));
    }
    final locked = busy || widget.controller.workerActive(t.slot);
    final visible = t.recipients
        .where((r) => recipientFilter == null || r.state == recipientFilter)
        .toList();
    final settled = t.recipients
        .where(
          (r) =>
              r.state != BroadcastRecipientState.pending &&
              r.state != BroadcastRecipientState.sending,
        )
        .length;
    final body = LayoutBuilder(
      builder: (c, box) => Column(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.48),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: NavoGlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.title.isEmpty ? bt('Untitled') : t.title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      '${bt('Account')}: ${t.accountName} · ${bt(t.kind.name)} · ${bt(t.state.name)}',
                    ),
                    if (t.reason.isNotEmpty) Text(broadcastReason(t.reason)),
                    if (t.state == BroadcastTaskState.draft) ...[
                      _photo(t.photo),
                      Text(t.source),
                    ],
                    if (t.retryAt > DateTime.now().millisecondsSinceEpoch)
                      Text(
                        '${bt('WaitUntil')}: ${DateTime.fromMillisecondsSinceEpoch(t.retryAt).toLocal()}',
                      ),
                    const SizedBox(height: 12),
                    Text(bt('PauseNotice')),
                    if (busy) const LinearProgressIndicator(),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (t.state == BroadcastTaskState.running)
                          _PrimaryButton(
                            onPressed: () => widget.controller.pause(t.id),
                            child: Text(bt('Pause')),
                          ),
                        if (t.state == BroadcastTaskState.paused)
                          _PrimaryButton(
                            onPressed: locked
                                ? null
                                : () => _run(
                                    () => widget.controller.resume(t.id),
                                  ),
                            child: Text(bt('Resume')),
                          ),
                        if (t.state != BroadcastTaskState.cancelled &&
                            t.state != BroadcastTaskState.running &&
                            t.recipients.any(
                              (r) =>
                                  r.state == BroadcastRecipientState.failed &&
                                  r.retryAllowed,
                            ))
                          _TextButton(
                            onPressed: locked
                                ? null
                                : () => _run(
                                    () => widget.controller.resume(
                                      t.id,
                                      retryFailed: true,
                                    ),
                                    retry: true,
                                  ),
                            child: Text(bt('Retry')),
                          ),
                        if (t.state == BroadcastTaskState.running ||
                            t.state == BroadcastTaskState.paused)
                          _TextButton(
                            onPressed: () => widget.controller.cancel(t.id),
                            child: Text(bt('CancelTask')),
                          ),
                        _TextButton(
                          onPressed: busy
                              ? null
                              : () => _run(
                                  () => widget.controller.reconcile(t.id),
                                ),
                          child: Text(bt('Refresh')),
                        ),
                        _TextButton(
                          onPressed: locked
                              ? null
                              : () => _run(() async {
                                  final copy = widget.controller.copy(t.id);
                                  final started = await _push<String>(
                                    context,
                                    BroadcastEditor(
                                      controller: widget.controller,
                                      task: copy,
                                    ),
                                  );
                                  if (!context.mounted) return;
                                  if (started != null) {
                                    await _push<void>(
                                      context,
                                      BroadcastDetail(
                                        controller: widget.controller,
                                        id: started,
                                      ),
                                    );
                                  }
                                }),
                          child: Text(bt('Copy')),
                        ),
                        if (t.state != BroadcastTaskState.running)
                          _TextButton(
                            onPressed: busy || widget.controller.taskBusy(t.id)
                                ? null
                                : () => _run(() async {
                                    final yes = await confirmDialog(
                                      context,
                                      title: bt('DeleteConfirm'),
                                      confirmText: bt('Delete'),
                                      cancelText: bt('Cancel'),
                                      destructive: true,
                                    );
                                    if (yes == true) {
                                      widget.controller.delete(t.id);
                                    }
                                  }),
                            child: Text(bt('Delete')),
                          ),
                      ],
                    ),

                    if (t.recipients.isNotEmpty)
                      LinearProgressIndicator(
                        value: settled / t.recipients.length,
                      ),
                  ],
                ),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _statusChip(
                  c,
                  bt('All'),
                  selected: recipientFilter == null,
                  onTap: () => setState(() => recipientFilter = null),
                ),
                ...BroadcastRecipientState.values.map(
                  (state) => Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: _statusChip(
                      c,
                      '${_recipientLabel(state)}: ${t.recipients.where((r) => r.state == state).length}',
                      selected: recipientFilter == state,
                      onTap: () => setState(() => recipientFilter = state),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: visible.length,
              itemBuilder: (c, i) {
                final r = visible[i];
                return _RecipientCard(
                  key: ValueKey(r.target.key),
                  title: r.target.title,
                  subtitle: [
                    r.target.topicTitle,
                    _recipientLabel(r.state),
                    broadcastReason(r.reason),
                    if (r.handled) bt('Handled'),
                  ].where((v) => v.isNotEmpty).join(' · '),
                  photo: t.photo,
                  text: r.text,
                  extra: [
                    if (r.state == BroadcastRecipientState.failed &&
                        !r.retryAllowed)
                      Text(bt('CannotRetry')),
                    if (r.retryAt > DateTime.now().millisecondsSinceEpoch)
                      Text(
                        '${bt('WaitUntil')}: ${DateTime.fromMillisecondsSinceEpoch(r.retryAt).toLocal()}',
                      ),
                  ],
                  actions: [
                    _TextButton(
                      onPressed: () => NavoRouter.openChatGlobally(
                        NavoChatTarget(
                          chatId: r.target.chatId,
                          title: r.target.title,
                          threadId: r.target.topicId == 0
                              ? null
                              : r.target.topicId,
                          messageId: r.state == BroadcastRecipientState.sent
                              ? r.messageId
                              : null,
                        ),
                        accountSlot: t.slot,
                      ),
                      child: Text(bt('OpenChat')),
                    ),
                    if (r.state == BroadcastRecipientState.uncertain &&
                        !r.handled)
                      _TextButton(
                        onPressed: () =>
                            widget.controller.markHandled(t.id, r.target.key),
                        child: Text(bt('MarkHandled')),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
    return widget.embedded ? body : _page(bt('Tasks'), body);
  }
}

class BroadcastLibrary extends StatefulWidget {
  const BroadcastLibrary({
    super.key,
    required this.controller,
    required this.slot,
    required this.owner,
    required this.templates,
  });
  final BroadcastController controller;
  final int slot, owner;
  final bool templates;
  @override
  State<BroadcastLibrary> createState() => _BroadcastLibraryState();
}

class _BroadcastLibraryState extends State<BroadcastLibrary> {
  bool busy = false;
  Future<void> _edit(Map<String, dynamic>? record) async {
    if (TdClient.shared.activeSlot != widget.slot) {
      _error(context, BroadcastError('accountChanged'));
      return;
    }
    setState(() => busy = true);
    try {
      if (widget.templates) {
        await _push<void>(
          context,
          BroadcastTemplateEditor(
            controller: widget.controller,
            slot: widget.slot,
            owner: widget.owner,
            initial: record,
          ),
        );
      } else {
        final name = await _name(context, record?['name'] as String? ?? '');
        if (name == null || !mounted) return;
        BroadcastKind? kind = record == null
            ? null
            : BroadcastKind.values.byName(record['kind'] as String);
        kind ??= await showGlassSheet<BroadcastKind>(
          context: context,
          builder: (c) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: BroadcastKind.values
                  .map(
                    (k) => ListTile(
                      title: Text(bt(k.name)),
                      onTap: () => Navigator.pop(c, k),
                    ),
                  )
                  .toList(),
            ),
          ),
        );
        if (kind == null || !mounted) return;
        final targets = await _push<List<BroadcastTarget>>(
          context,
          BroadcastTargetPicker(
            slot: widget.slot,
            kind: kind,
            initial: (record?['targets'] as List? ?? [])
                .map(
                  (t) => BroadcastTarget.fromJson(TdBroadcastGateway.object(t)),
                )
                .toList(),
          ),
        );
        if (targets == null) return;
        final id = record?['id'] as String? ?? broadcastId();
        widget.controller.store
            .saveRecord(id, widget.slot, widget.owner, 'list', {
              'id': id,
              'name': name,
              'kind': kind.name,
              'targets': targets.map((t) => t.toJson()).toList(),
            });
        widget.controller.changed();
      }
    } catch (e) {
      if (mounted) _error(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final records = widget.controller.store.records(
      widget.slot,
      widget.owner,
      widget.templates ? 'template' : 'list',
    );
    return _page(
      bt(widget.templates ? 'Templates' : 'Lists'),
      ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: records.length + 1,
        itemBuilder: (_, index) {
          if (index == 0) {
            return Column(
              children: [
                _PrimaryButton(
                  onPressed: busy ? null : () => _edit(null),
                  child: Text(bt('Add')),
                ),
                if (records.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(bt('Empty')),
                  ),
              ],
            );
          }
          final r = records[index - 1];
          return _BroadcastCard(
            key: ValueKey(r['id']),
            child: NavoGlassListTile(
              title: Text(r['name'] as String),
              subtitle: widget.templates
                  ? null
                  : Text(
                      '${bt(r['kind'] as String)} · ${(r['targets'] as List).length}',
                    ),
              onTap: busy ? null : () => _edit(r),
              trailing: NavoGlassIconButton(
                icon: const Icon(NavoGlyph.trash),
                onPressed: busy
                    ? null
                    : () => setState(() {
                        widget.controller.store.delete(r['id'] as String);
                        widget.controller.changed();
                      }),
              ),
            ),
          );
        },
      ),
    );
  }
}

class BroadcastTemplateEditor extends StatefulWidget {
  const BroadcastTemplateEditor({
    super.key,
    required this.controller,
    required this.slot,
    required this.owner,
    this.initial,
  });
  final BroadcastController controller;
  final int slot, owner;
  final Map<String, dynamic>? initial;
  @override
  State<BroadcastTemplateEditor> createState() =>
      _BroadcastTemplateEditorState();
}

class _BroadcastTemplateEditorState extends State<BroadcastTemplateEditor> {
  late final name = TextEditingController(
    text: widget.initial?['name'] as String? ?? '',
  );
  late final source = TextEditingController(
    text: widget.initial?['source'] as String? ?? '',
  );
  late final fallback = TextEditingController(
    text: widget.initial?['fallback'] as String? ?? bt('DefaultName'),
  );
  late String? photo = widget.initial?['photo'] as String?;
  late bool markdown = widget.initial?['markdown'] == true;
  @override
  void dispose() {
    name.dispose();
    source.dispose();
    fallback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _page(
    bt('Templates'),
    ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _BroadcastField(
          controller: name,
          decoration: InputDecoration(labelText: bt('Name')),
        ),
        _BroadcastField(
          controller: source,
          minLines: 6,
          maxLines: 14,
          decoration: InputDecoration(
            labelText: bt('Message'),
            helperText: bt(markdown ? 'FormatHelp' : 'PlainHelp'),
          ),
        ),
        _BroadcastField(
          controller: fallback,
          decoration: InputDecoration(labelText: bt('Fallback')),
        ),
        NavoGlassSwitchTile(
          value: markdown,
          title: Text(bt('UseMarkdown')),
          onChanged: (v) => setState(() => markdown = v),
        ),
        _photo(photo),
        _TextButton(
          onPressed: () async {
            final picked = await FilePicker.platform.pickFiles(
              type: FileType.image,
            );
            if (picked?.files.single.path != null && mounted) {
              setState(
                () => photo = widget.controller.store.importPhoto(
                  picked!.files.single.path!,
                ),
              );
            }
          },
          child: Text(bt('Photo')),
        ),
        if (photo != null)
          _TextButton(
            onPressed: () => setState(() => photo = null),
            child: Text(bt('RemovePhoto')),
          ),
        _PrimaryButton(
          onPressed: () async {
            try {
              if (TdClient.shared.activeSlot != widget.slot) {
                throw BroadcastError('accountChanged');
              }
              if (name.text.trim().isEmpty) {
                throw BroadcastError('nameRequired');
              }
              if (markdown) await widget.controller.gateway.parse(source.text);
              final id = widget.initial?['id'] as String? ?? broadcastId();
              widget.controller.store
                  .saveRecord(id, widget.slot, widget.owner, 'template', {
                    'id': id,
                    'name': name.text.trim(),
                    'source': source.text,
                    'markdown': markdown,
                    'fallback': fallback.text,
                    'photo': photo,
                  });
              widget.controller.changed();
              if (context.mounted) Navigator.pop(context);
            } catch (e) {
              if (context.mounted) _error(context, e);
            }
          },
          child: Text(bt('Save')),
        ),
      ],
    ),
  );
}
