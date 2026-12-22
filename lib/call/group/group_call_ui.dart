import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../components/app_icons.dart';
import '../../components/auto_pagination_trigger.dart';
import '../../components/confirm_dialog.dart'
    show NavoGlassAction, showNavoGlassActionSheet;
import '../../components/glass_popup_menu.dart';
import '../../components/navo_glass_components.dart';
import '../../components/navo_glass_dialog.dart';
import '../../components/search_field.dart';
import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/glass_surface_style.dart';
import '../call_action_control.dart';
import '../call_device_policy.dart';
import '../call_session_coordinator.dart';
import '../mobile_screen_consent.dart';
import 'group_call_banner_state.dart';
import 'group_call_manager.dart';
import 'group_call_media_engine.dart';
import 'group_call_screen_picker.dart';
import 'group_call_store.dart';

String gc(BuildContext context, String key) =>
    AppLocalizations.of(context).t('groupCall$key');
Future<bool> confirmCallReplacement(BuildContext context) async {
  final td = TdClient.shared, slot = TdClient.shared.activeSlot;
  final client = td.clientId(slot);
  if (!CallSessionCoordinator.shared.occupied) return true;
  final yes = await showNavoGlassDialog<bool>(
    context: context,
    builder: (c) => NavoGlassDialog(
      title: Text(gc(c, 'ReplaceTitle')),
      content: Text(gc(c, 'ReplaceBody')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: Text(gc(c, 'Cancel')),
        ),
        NavoGlassButton(
          prominent: true,
          onPressed: () => Navigator.pop(c, true),
          child: Text(gc(c, 'Continue')),
        ),
      ],
    ),
  );
  if (yes != true ||
      !context.mounted ||
      client == null ||
      !td.isClientActiveForSlot(slot, client)) {
    return false;
  }
  await CallSessionCoordinator.shared.stopCurrent();
  return true;
}

void groupCallError(BuildContext context, Object error) {
  if (!context.mounted) return;
  final message = error is GroupCallSharingException
      ? 'screen_${error.stage}'
      : error is StateError
      ? error.message.toString()
      : error is PlatformException || error is MissingPluginException
      ? 'media_operation_failed'
      : 'connection_failed';
  showToast(context, gc(context, 'Error_$message'));
}

enum _GroupCallExitChoice { leave, endAll }

final Set<GroupCallManager> _pendingExitChoices = <GroupCallManager>{};

Future<void> leaveGroupCallFromUi(
  BuildContext context,
  GroupCallManager manager,
) async {
  final epoch = manager.generation;
  if (!manager.active) return;
  if (!_pendingExitChoices.add(manager)) return;
  try {
    var choice = _GroupCallExitChoice.leave;
    if (manager.store.canManage) {
      final selected = await showNavoGlassDialog<_GroupCallExitChoice>(
        context: context,
        builder: (c) => NavoGlassDialog(
          title: Text(gc(c, 'LeaveTitle')),
          content: Text(gc(c, 'LeaveBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(gc(c, 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, _GroupCallExitChoice.leave),
              child: Text(gc(c, 'LeaveOnly')),
            ),
            NavoGlassButton(
              prominent: true,
              tint: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
              onPressed: () => Navigator.pop(c, _GroupCallExitChoice.endAll),
              child: Text(gc(c, 'EndAll')),
            ),
          ],
        ),
      );
      if (selected == null) return;
      choice = selected;
    }
    if (!manager.current(epoch)) return;
    try {
      if (choice == _GroupCallExitChoice.endAll) {
        await manager.action('endGroupCall');
        if (!manager.current(epoch)) return;
      }
      await manager.leave();
    } catch (error) {
      if (context.mounted && manager.current(epoch)) {
        groupCallError(context, error);
      }
    }
  } finally {
    _pendingExitChoices.remove(manager);
  }
}

Future<void> openGroupCall(
  BuildContext context,
  int chatId, {
  String inviteHash = '',
}) async {
  final manager = GroupCallManager.shared;
  if (manager.active &&
      manager.chatId == chatId &&
      TdClient.shared.isClientActiveForSlot(manager.slot, manager.clientId)) {
    manager.expanded = true;
    manager.changed();
    return;
  }
  if (!GroupCallManager.releaseEnabled) {
    groupCallError(context, StateError('feature_disabled'));
    return;
  }
  final td = TdClient.shared, slot = TdClient.shared.activeSlot;
  final client = td.clientId(slot);
  if (client == null) return;
  Future<Map<String, dynamic>> query(
    String type, [
    Map<String, dynamic> args = const {},
  ]) {
    if (!td.isClientActiveForSlot(slot, client)) {
      throw StateError('call_not_active');
    }
    return td.queryTo({'@type': type, ...args}, client);
  }

  try {
    await requireGroupCallMedia(manager.engine);
    final chat = await query('getChat', {'chat_id': chatId});
    final type = chat.obj('type');
    final channel = type?.boolean('is_channel') == true;
    final peer = await query(
      type?.type == 'chatTypeBasicGroup' ? 'getBasicGroup' : 'getSupergroup',
      {
        type?.type == 'chatTypeBasicGroup' ? 'basic_group_id' : 'supergroup_id':
            type?.int64('basic_group_id') ?? type?.int64('supergroup_id'),
      },
    );
    final status = peer.obj('status');
    final creator = status?.type == 'chatMemberStatusCreator';
    final manage =
        creator ||
        status?.obj('rights')?.boolean('can_manage_video_chats') == true;
    final callId = chat.obj('video_chat')?.integer('group_call_id') ?? 0;
    final call = callId == 0
        ? <String, dynamic>{}
        : await query('getGroupCall', {'group_call_id': callId});
    final identities = await query('getVideoChatAvailableParticipants', {
      'chat_id': chatId,
    });
    final senders = (identities['senders'] as List? ?? [])
        .map((v) => Map<String, dynamic>.from(v as Map))
        .toList();
    final names = <String, String>{};
    for (final sender in senders) {
      if (sender.type == 'messageSenderUser') {
        final user = await query('getUser', {'user_id': sender['user_id']});
        names[groupParticipantKey(sender)] = TDParse.userName(user);
      } else {
        final item = await query('getChat', {'chat_id': sender['chat_id']});
        names[groupParticipantKey(sender)] = item.str('title') ?? '';
      }
    }
    if (!context.mounted || !td.isClientActiveForSlot(slot, client)) return;
    await showNavoGlassDialog<void>(
      context: context,
      builder: (_) => _GroupCallJoinDialog(
        chat: chat,
        call: call,
        identities: senders,
        names: names,
        canManage: manage,
        creator: creator,
        query: query,
        slot: slot,
        clientId: client,
        inviteHash: inviteHash,
        channel: channel,
      ),
    );
  } catch (e) {
    if (context.mounted) groupCallError(context, e);
  }
}

typedef _UiQuery =
    Future<Map<String, dynamic>> Function(String, [Map<String, dynamic>]);

class _GroupCallJoinDialog extends StatefulWidget {
  const _GroupCallJoinDialog({
    required this.chat,
    required this.call,
    required this.identities,
    required this.names,
    required this.canManage,
    required this.creator,
    required this.query,
    required this.slot,
    required this.clientId,
    required this.inviteHash,
    required this.channel,
  });
  final Map<String, dynamic> chat, call;
  final List<Map<String, dynamic>> identities;
  final Map<String, String> names;
  final bool canManage, creator, channel;
  final _UiQuery query;
  final int slot, clientId;
  final String inviteHash;
  @override
  State<_GroupCallJoinDialog> createState() => _GroupCallJoinDialogState();
}

class _GroupCallJoinDialogState extends State<_GroupCallJoinDialog> {
  late final title = TextEditingController(text: widget.chat.str('title'));
  late Map<String, dynamic>? identity =
      widget.identities
          .where(
            (s) =>
                groupParticipantKey(s) ==
                groupParticipantKey(
                  widget.chat
                          .obj('video_chat')
                          ?.obj('default_participant_id') ??
                      {},
                ),
          )
          .firstOrNull ??
      widget.identities.firstOrNull;
  DateTime? schedule;
  bool rtmp = false, busy = false, showKey = false;
  Map<String, dynamic>? credentials;
  String error = '';
  late Map<String, dynamic> call = widget.call;
  int get callId => call.integer('id') ?? 0;
  bool get scheduled => (call.integer('scheduled_start_date') ?? 0) > 0;
  Future<void> run(Future<void> Function() body) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await body();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = gc(
            context,
            'Error_${e is StateError ? e.message : 'connection_failed'}',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    title.dispose();
    credentials = null;
    super.dispose();
  }

  Future<void> enter() async {
    if (!TdClient.shared.isClientActiveForSlot(widget.slot, widget.clientId)) {
      return;
    }
    if ((schedule == null && !await confirmCallReplacement(context)) ||
        !mounted ||
        !TdClient.shared.isClientActiveForSlot(widget.slot, widget.clientId)) {
      return;
    }
    var id = callId;
    if (id == 0) {
      if (!widget.canManage) throw StateError('admin_required');
      if (identity != null) {
        await widget.query('setVideoChatDefaultParticipant', {
          'chat_id': widget.chat['id'],
          'default_participant_id': identity,
        });
      }
      final created = await widget.query('createVideoChat', {
        'chat_id': widget.chat['id'],
        'title': title.text.trim(),
        'start_date': schedule == null
            ? 0
            : schedule!.millisecondsSinceEpoch ~/ 1000,
        'is_rtmp_stream': rtmp,
      });
      id = created.integer('id') ?? 0;
      if (schedule != null) {
        if (mounted) Navigator.pop(context);
        return;
      }
    } else if (scheduled) {
      if (!TdClient.shared.isClientActiveForSlot(
        widget.slot,
        widget.clientId,
      )) {
        return;
      }
      await widget.query('startScheduledVideoChat', {'group_call_id': id});
    }
    if (!TdClient.shared.isClientActiveForSlot(widget.slot, widget.clientId)) {
      return;
    }
    await GroupCallManager.shared.join(
      accountSlot: widget.slot,
      accountClientId: widget.clientId,
      targetChatId: widget.chat.int64('id')!,
      callId: id,
      identity: identity,
      name: title.text,
      hash: widget.inviteHash,
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => NavoGlassDialog(
    title: Text(gc(context, widget.channel ? 'Live' : 'VideoChat')),
    scrollMode: OverlayScrollMode.content,
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (callId != 0)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.sensors_rounded),
                title: Text(
                  widget.chat.str('title') ?? gc(context, 'VideoChat'),
                ),
                subtitle: Text(gc(context, scheduled ? 'ManualStart' : 'Join')),
              ),
            if (widget.identities.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: identity == null
                    ? null
                    : groupParticipantKey(identity!),
                decoration: InputDecoration(labelText: gc(context, 'Identity')),
                items: widget.identities
                    .map(
                      (s) => DropdownMenuItem(
                        value: groupParticipantKey(s),
                        child: Text(
                          widget.names[groupParticipantKey(s)] ??
                              gc(context, 'Self'),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: busy
                    ? null
                    : (key) => setState(
                        () => identity = widget.identities.firstWhere(
                          (s) => groupParticipantKey(s) == key,
                        ),
                      ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.shield_outlined, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      gc(
                        context,
                        widget.channel && !widget.canManage
                            ? 'ViewerHint'
                            : widget.channel
                            ? 'PublisherHint'
                            : 'JoinMutedHint',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (callId == 0 && widget.canManage) ...[
              TextField(
                controller: title,
                maxLength: 64,
                decoration: InputDecoration(labelText: gc(context, 'Title')),
              ),
              ListTile(
                title: Text(gc(context, 'Schedule')),
                subtitle: schedule == null
                    ? null
                    : Text(DateFormat.yMd().add_Hm().format(schedule!)),
                trailing: schedule == null
                    ? const Icon(NavoGlyph.clock)
                    : NavoGlassIconButton(
                        onPressed: () => setState(() => schedule = null),
                        icon: const Icon(NavoGlyph.xmark),
                      ),
                onTap: busy
                    ? null
                    : () async {
                        final now = DateTime.now();
                        final date = await showDatePicker(
                          context: context,
                          firstDate: now,
                          lastDate: now.add(const Duration(days: 8)),
                          initialDate: now,
                        );
                        if (!context.mounted || date == null) return;
                        final time = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay.now(),
                        );
                        if (!mounted || time == null) return;
                        final chosen = DateTime(
                          date.year,
                          date.month,
                          date.day,
                          time.hour,
                          time.minute,
                        );
                        if (chosen.isBefore(
                              DateTime.now().add(const Duration(seconds: 10)),
                            ) ||
                            chosen.isAfter(
                              DateTime.now().add(const Duration(days: 8)),
                            )) {
                          if (context.mounted) {
                            groupCallError(
                              context,
                              StateError('schedule_invalid'),
                            );
                          }
                          return;
                        }
                        setState(() => schedule = chosen);
                      },
              ),
              NavoGlassSwitchTile(
                title: Text(gc(context, 'External')),
                value: rtmp,
                onChanged: busy
                    ? null
                    : (value) => run(() async {
                        if (value) {
                          credentials = await widget.query(
                            'getVideoChatRtmpUrl',
                            {'chat_id': widget.chat['id']},
                          );
                        }
                        if (mounted) setState(() => rtmp = value);
                      }),
              ),
            ],
            if (callId != 0 &&
                call.boolean('is_rtmp_stream') == true &&
                widget.canManage)
              TextButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        credentials = await widget.query(
                          'getVideoChatRtmpUrl',
                          {'chat_id': widget.chat['id']},
                        );
                        rtmp = true;
                      }),
                child: Text(gc(context, 'External')),
              ),
            if (rtmp && credentials != null) ...[
              ListTile(
                title: Text(gc(context, 'Server')),
                subtitle: SelectableText(credentials!.str('url') ?? ''),
                trailing: NavoGlassIconButton(
                  icon: const Icon(NavoGlyph.copy),
                  onPressed: () => Clipboard.setData(
                    ClipboardData(text: credentials!.str('url') ?? ''),
                  ),
                ),
              ),
              ListTile(
                title: Text(gc(context, 'Key')),
                subtitle: Text(
                  showKey ? credentials!.str('stream_key') ?? '' : '••••••••',
                ),
                trailing: NavoActionRow(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NavoGlassIconButton(
                      icon: Icon(showKey ? NavoGlyph.eyeSlash : NavoGlyph.eye),
                      onPressed: () => setState(() => showKey = !showKey),
                    ),
                    NavoGlassIconButton(
                      icon: const Icon(NavoGlyph.copy),
                      onPressed: () => Clipboard.setData(
                        ClipboardData(
                          text: credentials!.str('stream_key') ?? '',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.creator)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          final yes = await showNavoGlassDialog<bool>(
                            context: context,
                            builder: (c) => NavoGlassDialog(
                              title: Text(gc(c, 'ResetKey')),
                              content: Text(gc(c, 'ResetKeyBody')),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(c, false),
                                  child: Text(gc(c, 'Cancel')),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(c, true),
                                  child: Text(gc(c, 'Continue')),
                                ),
                              ],
                            ),
                          );
                          if (yes == true) {
                            credentials = await widget.query(
                              'replaceVideoChatRtmpUrl',
                              {'chat_id': widget.chat['id']},
                            );
                          }
                        }),
                  child: Text(gc(context, 'ResetKey')),
                ),
            ],
            if (scheduled) ...[
              Text(
                DateFormat.yMd().add_Hm().format(
                  DateTime.fromMillisecondsSinceEpoch(
                    call.integer('scheduled_start_date')! * 1000,
                  ),
                ),
              ),
              Text(gc(context, 'ManualStart')),
              NavoGlassSwitchTile(
                title: Text(gc(context, 'Notify')),
                value: call.boolean('enabled_start_notification') == true,
                onChanged: busy
                    ? null
                    : (value) => run(() async {
                        await widget
                            .query('toggleVideoChatEnabledStartNotification', {
                              'group_call_id': callId,
                              'enabled_start_notification': value,
                            });
                        call = {...call, 'enabled_start_notification': value};
                      }),
              ),
            ],
            if (callId == 0 && !widget.canManage) Text(gc(context, 'NoActive')),
            if (error.isNotEmpty)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (busy) const LinearProgressIndicator(),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: Text(gc(context, 'Cancel')),
      ),
      if ((!scheduled && callId != 0) || widget.canManage)
        NavoGlassButton(
          prominent: true,
          onPressed: busy ? null : () => run(enter),
          child: Text(
            gc(
              context,
              callId == 0
                  ? schedule == null
                        ? 'Start'
                        : 'Schedule'
                  : scheduled
                  ? 'Start'
                  : 'Join',
            ),
          ),
        ),
    ],
  );
}

class GroupCallOverlay extends StatelessWidget {
  const GroupCallOverlay({
    super.key,
    this.desktopFallback = false,
    this.onReopen,
  });
  final bool desktopFallback;
  final VoidCallback? onReopen;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: GroupCallManager.shared,
    builder: (context, _) {
      final m = GroupCallManager.shared;
      if (!m.active) return const SizedBox.shrink();
      final desktop = CallDevicePolicy.current.desktop;
      if (m.expanded && (!desktop || desktopFallback)) {
        return Positioned.fill(
          child: Stack(
            children: [
              Positioned.fill(child: GroupCallScreen(manager: m)),
              if (desktopFallback)
                Positioned(
                  left: 16,
                  bottom: 16,
                  child: NavoGlassButton(
                    onPressed: onReopen,
                    child: Text(AppStrings.t(AppStringKeys.videoPlayerRetry)),
                  ),
                ),
            ],
          ),
        );
      }
      return Positioned(
        top: MediaQuery.paddingOf(context).top + 8,
        right: 12,
        left: 12,
        child: NavoGlassCard(
          semantic: GlassSemantic.overlay,
          padding: EdgeInsets.zero,
          child: ListTile(
            dense: true,
            leading: Icon(m.store.isRtmp ? Icons.live_tv : Icons.video_call),
            title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(gc(context, 'Phase_${m.phase.name}')),
            onTap: () {
              if (desktop && !desktopFallback) {
                onReopen?.call();
              } else {
                m.expanded = true;
                m.changed();
              }
            },
            trailing: NavoGlassIconButton(
              semanticLabel: gc(context, 'Leave'),
              icon: const Icon(Icons.call_end),
              onPressed: () => leaveGroupCallFromUi(context, m),
            ),
          ),
        ),
      );
    },
  );
}

class GroupCallScreen extends StatefulWidget {
  const GroupCallScreen({super.key, required this.manager});
  final GroupCallManager manager;
  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  final Map<String, String> names = {};
  GroupCallManager get m => widget.manager;
  bool operationBusy = false;
  bool _loadingParticipants = false;
  bool _participantsLoadFailed = false;

  Future<void> _loadMoreParticipants() async {
    if (_loadingParticipants ||
        !m.active ||
        m.store.call.boolean('loaded_all_participants') == true) {
      return;
    }
    final epoch = m.generation;
    setState(() {
      _loadingParticipants = true;
      _participantsLoadFailed = false;
    });
    try {
      await m.action('loadGroupCallParticipants', {'limit': 100});
    } catch (_) {
      if (mounted && m.current(epoch)) {
        setState(() => _participantsLoadFailed = true);
      }
    } finally {
      if (mounted) setState(() => _loadingParticipants = false);
    }
  }

  Future<void> run(Future<dynamic> Function() action) async {
    if (operationBusy) return;
    setState(() => operationBusy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) groupCallError(context, e);
    } finally {
      if (mounted) setState(() => operationBusy = false);
    }
  }

  Future<String> name(Map<String, dynamic> sender) async {
    final key = groupParticipantKey(sender);
    if (names.containsKey(key)) return names[key]!;
    final result = sender.type == 'messageSenderUser'
        ? await m.request('getUser', {'user_id': sender['user_id']})
        : await m.request('getChat', {'chat_id': sender['chat_id']});
    return names[key] = sender.type == 'messageSenderUser'
        ? TDParse.userName(result)
        : result.str('title') ?? '';
  }

  Future<void> manage(String action) async {
    final epoch = m.generation;
    switch (action) {
      case 'title':
        final text = await input('Title', m.title);
        if (!mounted || !m.current(epoch)) return;
        if (text != null) await m.action('setVideoChatTitle', {'title': text});
      case 'muteNew':
        await m.action('toggleVideoChatMuteNewParticipants', {
          'mute_new_participants':
              m.store.call.boolean('mute_new_participants') != true,
        });
      case 'record':
        if ((m.store.call.integer('record_duration') ?? 0) > 0) {
          await m.action('endGroupCallRecording');
          if (mounted) {
            showToast(context, gc(context, 'RecordingSaved'));
          }
        } else {
          final mode = await showNavoGlassDialog<int>(
            context: context,
            builder: (c) => NavoGlassDialog(
              title: Text(gc(c, 'Record')),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in [
                    (0, 'RecordAudio'),
                    (1, 'RecordLandscape'),
                    (2, 'RecordPortrait'),
                  ])
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(c, item.$1),
                      child: Text(gc(c, item.$2)),
                    ),
                ],
              ),
            ),
          );
          if (!mounted || !m.current(epoch)) return;
          if (mode != null) {
            await m.action('startGroupCallRecording', {
              'title': m.title,
              'record_video': mode > 0,
              'use_portrait_orientation': mode == 2,
            });
          }
        }
      case 'link':
        final link = await m.inviteLink();
        if (!mounted || !m.current(epoch)) return;
        await Clipboard.setData(ClipboardData(text: link));
      case 'invite':
        await invite();
      case 'end':
        final yes = await showNavoGlassDialog<bool>(
          context: context,
          builder: (c) => NavoGlassDialog(
            title: Text(gc(c, 'EndAll')),
            content: Text(gc(c, 'EndAllBody')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(gc(c, 'Cancel')),
              ),
              NavoGlassButton(
                prominent: true,
                tint: Theme.of(c).colorScheme.error,
                foregroundColor: Theme.of(c).colorScheme.onError,
                onPressed: () => Navigator.pop(c, true),
                child: Text(gc(c, 'EndAll')),
              ),
            ],
          ),
        );
        if (!mounted || !m.current(epoch)) return;
        if (yes == true) {
          await m.action('endGroupCall');
          await m.leave();
        }
    }
  }

  Future<String?> input(String label, String initial) async {
    return showNavoGlassDialog<String>(
      context: context,
      builder: (_) => _GroupCallTextInputDialog(label: label, initial: initial),
    );
  }

  Future<void> invite() async {
    final epoch = m.generation;
    final result = await m.request('searchChatMembers', {
      'chat_id': m.chatId,
      'query': '',
      'limit': 100,
      'filter': null,
    });
    var users = (result['members'] as List? ?? [])
        .map((v) => Map<String, dynamic>.from(v as Map))
        .where((v) => v.obj('member_id')?.type == 'messageSenderUser')
        .toList();
    final selected = <int>{};
    if (!mounted) return;
    final yes = await showNavoGlassDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => NavoGlassDialog(
          title: Text(gc(c, 'Invite')),
          scrollMode: OverlayScrollMode.content,
          content: SizedBox(
            width: 360,
            height: 350,
            child: Column(
              children: [
                NavoSearchField(
                  placeholder: gc(c, 'SearchMembers'),
                  autocorrect: true,
                  onSubmitted: (text) => run(() async {
                    final result = await m.request('searchChatMembers', {
                      'chat_id': m.chatId,
                      'query': text,
                      'limit': 100,
                      'filter': null,
                    });
                    if (!c.mounted) return;
                    set(
                      () => users = (result['members'] as List? ?? [])
                          .map((v) => Map<String, dynamic>.from(v as Map))
                          .where(
                            (v) =>
                                v.obj('member_id')?.type == 'messageSenderUser',
                          )
                          .toList(),
                    );
                  }),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final member in users)
                        FutureBuilder<String>(
                          future: name(member.obj('member_id')!),
                          builder: (c, snap) {
                            final id = member
                                .obj('member_id')!
                                .int64('user_id')!;
                            return CheckboxListTile(
                              title: Text(snap.data ?? gc(c, 'Participant')),
                              value: selected.contains(id),
                              onChanged: (value) => set(() {
                                if (value == true && selected.length < 10) {
                                  selected.add(id);
                                } else {
                                  selected.remove(id);
                                }
                              }),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(gc(c, 'Cancel')),
            ),
            NavoGlassButton(
              prominent: true,
              onPressed: selected.isEmpty ? null : () => Navigator.pop(c, true),
              child: Text(gc(c, 'Invite')),
            ),
          ],
        ),
      ),
    );
    if (!mounted || !m.current(epoch)) return;
    if (yes == true) {
      await m.action('inviteVideoChatParticipants', {
        'user_ids': selected.toList(),
      });
    }
  }

  Future<void> toggleCamera() async {
    if (m.videoEnabled) {
      await m.setVideo(false);
      return;
    }
    if (CallDevicePolicy.current.cameraSelection && !await chooseCamera()) {
      return;
    }
    await m.setVideo(true);
  }

  Future<bool> chooseCamera() async {
    final epoch = m.generation;
    final devices = await m.listCameraDevices();
    if (!mounted || !m.current(epoch)) return false;
    if (devices.isEmpty) throw StateError('video_unavailable');
    final id = await showNavoGlassActionSheet<String>(
      context: context,
      title: AppStringKeys.callSelectCamera,
      actions: devices
          .map(
            (d) => NavoGlassAction<String>(
              label: d['name'].toString(),
              value: d['id'].toString(),
            ),
          )
          .toList(),
    );
    if (id == null || !mounted || !m.current(epoch)) return false;
    await m.selectCamera(id);
    if (!mounted || !m.current(epoch)) return false;
    return true;
  }

  Future<void> shareScreen() async {
    final epoch = m.generation;
    if (m.sharing || m.startingShare) {
      try {
        await m.setSharing(null);
      } catch (error) {
        if (mounted && m.current(epoch)) groupCallError(context, error);
      }
      return;
    }
    if (CallDevicePolicy.current.mobile) {
      if (await confirmMobileScreenShare(context) &&
          mounted &&
          m.current(epoch)) {
        await m.setSharing(CallDevicePolicy.mobileScreen);
      }
      return;
    }
    final sources = await m.listScreenSources();
    if (!mounted || !m.current(epoch)) return;
    final source = await showNavoGlassDialog<String>(
      context: context,
      builder: (c) => GroupCallScreenPicker(
        sources: sources,
        preview: (id, width) async {
          if (!m.current(epoch)) return null;
          final bytes = await m.screenSourcePreview(id, width);
          return m.current(epoch) ? bytes : null;
        },
      ),
    );
    if (mounted && m.current(epoch) && source != null) {
      await m.setSharing(source);
    }
  }

  Widget video(String endpoint, Map<String, dynamic>? texture) => InkWell(
    onTap: () {
      m.pinned = m.pinned == endpoint ? null : endpoint;
      m.videoPage = 0;
      unawaited(m.syncSubscriptions());
      m.changed();
    },
    child: Container(
      color: Colors.black,
      child: texture == null
          ? Center(
              child: Text(
                gc(context, 'Waiting'),
                style: const TextStyle(color: Colors.white),
              ),
            )
          : FittedBox(
              child: SizedBox(
                width: (texture['width'] as num).toDouble(),
                height: (texture['height'] as num).toDouble(),
                child: texture['textureId'] != null
                    ? Texture(textureId: (texture['textureId'] as num).toInt())
                    : AndroidView(
                        viewType: 'navo/group_video_view',
                        creationParams: {'role': endpoint},
                        creationParamsCodec: const StandardMessageCodec(),
                      ),
              ),
            ),
    ),
  );
  bool? _showParticipants;

  bool get _hasVisual =>
      m.store.isRtmp ||
      m.visibleVideos.isNotEmpty ||
      m.videoEnabled ||
      m.sharing;

  bool get _participantsVisible => _showParticipants ?? !_hasVisual;

  Widget _participantPanel() {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
            child: Row(
              children: [
                Icon(NavoGlyph.users, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    gc(context, 'Participants'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '${m.store.participants.length}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              key: const ValueKey('group-participants'),
              itemCount:
                  m.store.participants.length +
                  (m.store.call.boolean('loaded_all_participants') == true
                      ? 0
                      : 1),
              itemBuilder: (context, index) {
                if (index == m.store.participants.length) {
                  return AutoPaginationTrigger(
                    hasMore:
                        m.active &&
                        m.store.call.boolean('loaded_all_participants') != true,
                    loading: _loadingParticipants,
                    failed: _participantsLoadFailed,
                    pageKey: m.store.participants.length,
                    scopeKey:
                        '${m.slot}:${m.clientId}:${m.groupCallId}:${m.generation}',
                    onLoadMore: _loadMoreParticipants,
                    onRetry: () => unawaited(_loadMoreParticipants()),
                  );
                }
                final p = m.store.participants[index];
                final canMute = p.boolean('can_be_muted_for_all_users') == true;
                final canUnmute =
                    p.boolean('can_be_unmuted_for_all_users') == true;
                final isSelf = p.boolean('is_current_user') == true;
                return FutureBuilder<String>(
                  future: name(p.obj('participant_id')!),
                  builder: (context, snapshot) => ListTile(
                    leading: CircleAvatar(
                      child: Icon(
                        p.boolean('is_hand_raised') == true
                            ? Icons.front_hand
                            : p.boolean('is_speaking') == true
                            ? Icons.graphic_eq
                            : NavoGlyph.person,
                      ),
                    ),
                    title: Text(
                      snapshot.data ?? gc(context, 'Participant'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: p.boolean('is_hand_raised') == true
                        ? Text(gc(context, 'RaiseHand'))
                        : p.boolean('is_speaking') == true
                        ? Text(gc(context, 'Unmute'))
                        : null,
                    trailing: isSelf
                        ? Text(gc(context, 'Self'))
                        : canMute || canUnmute
                        ? GlassPopupMenu<String>(
                            onSelected: (value) => run(
                              () => m
                                  .action('toggleGroupCallParticipantIsMuted', {
                                    'participant_id': p['participant_id'],
                                    'is_muted': value == 'mute',
                                  }),
                            ),
                            trigger: const AppIcon(
                              HeroAppIcons.ellipsisVertical,
                            ),
                            tooltip: gc(context, 'Manage'),
                            items: [
                              if (canMute)
                                NavoMenuItem<String>(
                                  value: 'mute',
                                  title: gc(context, 'Mute'),
                                ),
                              if (canUnmute)
                                NavoMenuItem<String>(
                                  value: 'unmute',
                                  title: gc(context, 'AllowSpeak'),
                                ),
                            ],
                          )
                        : null,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _videoStage() {
    if (m.store.isRtmp) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: video('unified', m.textures['unified']),
      );
    }
    final videos = m.visibleVideos;
    final focus =
        videos.where((v) => v['endpoint_id'] == m.pinned).firstOrNull ??
        videos.where((v) => v['screen'] == true).firstOrNull;
    final tiles = videos.where((v) => v != focus).toList();
    final tileCount =
        tiles.length + (m.videoEnabled ? 1 : 0) + (m.sharing ? 1 : 0);
    if (focus == null && tileCount == 0) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.graphic_eq_rounded,
              size: 64,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              gc(context, 'Phase_${m.phase.name}'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 850
            ? 3
            : constraints.maxWidth >= 480
            ? 2
            : 1;
        return Column(
          children: [
            if (focus != null)
              Expanded(
                flex: 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: video(
                    focus.str('endpoint_id')!,
                    m.textures[focus.str('endpoint_id')],
                  ),
                ),
              ),
            if (focus != null && tileCount > 0) const SizedBox(height: 8),
            if (tileCount > 0)
              Expanded(
                flex: focus == null ? 1 : 2,
                child: GridView.count(
                  crossAxisCount: columns,
                  childAspectRatio: 16 / 10,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  children: [
                    if (m.videoEnabled)
                      _previewTile(
                        'local',
                        'LocalPreview',
                        m.textures['local'],
                      ),
                    if (m.sharing)
                      _previewTile(
                        'local_screen',
                        'LocalScreenPreview',
                        m.textures['local_screen'],
                      ),
                    ...tiles.map(
                      (v) => ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: video(
                          v.str('endpoint_id')!,
                          m.textures[v.str('endpoint_id')],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (videos.isNotEmpty)
              NavoActionRow(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  NavoGlassIconButton(
                    semanticLabel: gc(context, 'More'),
                    onPressed: m.videoPage == 0
                        ? null
                        : () {
                            m.videoPage--;
                            unawaited(m.syncSubscriptions());
                            m.changed();
                          },
                    icon: Icon(NavoGlyph.back(context)),
                  ),
                  Text('${m.videoPage + 1}'),
                  NavoGlassIconButton(
                    semanticLabel: gc(context, 'More'),
                    onPressed: !m.hasMoreVideos
                        ? null
                        : () {
                            m.videoPage++;
                            unawaited(m.syncSubscriptions());
                            m.changed();
                          },
                    icon: Icon(NavoGlyph.next(context)),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _previewTile(
    String endpoint,
    String label,
    Map<String, dynamic>? texture,
  ) {
    return Semantics(
      key: endpoint == 'local_screen'
          ? const ValueKey('group-local-screen-preview')
          : const ValueKey('group-local-camera-preview'),
      label: gc(context, label),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          children: [
            Positioned.fill(
              child:
                  endpoint == 'local_screen' &&
                      texture == null &&
                      CallDevicePolicy.current.mobile
                  ? const Center(
                      child: Icon(Icons.screen_share, color: Colors.white),
                    )
                  : video(endpoint, texture),
            ),
            Positioned(
              left: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .72),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Text(
                    gc(context, label),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _controlBar() {
    final canStopSharing = m.sharing || m.startingShare;
    Widget action(
      IconData icon,
      String key,
      VoidCallback? onPressed, {
      bool active = false,
      bool danger = false,
      bool busy = false,
    }) => CallActionControl(
      icon: icon,
      label: gc(context, key),
      onPressed: onPressed,
      active: active,
      danger: danger,
      busy: busy,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
      child: NavoActionWrap(
        onMedia: true,
        key: const ValueKey('group-call-controls'),
        alignment: WrapAlignment.center,
        spacing: 4,
        runSpacing: 8,
        children: [
          if (!m.store.isRtmp) ...[
            if (m.store.canSpeak || !m.muted)
              action(
                m.muted ? Icons.mic_off : Icons.mic,
                m.muted ? 'Unmute' : 'Mute',
                (operationBusy || m.controlsBusy)
                    ? null
                    : () => run(() => m.setMuted(!m.muted)),
                active: !m.muted,
                busy: operationBusy || m.controlsBusy,
              ),
            action(
              m.handRaised ? Icons.front_hand : Icons.front_hand_outlined,
              m.handRaised ? 'LowerHand' : 'RaiseHand',
              m.handBusy || operationBusy || m.controlsBusy
                  ? null
                  : () => run(m.toggleHandRaised),
              active: m.handRaised,
              busy: m.handBusy,
            ),
            if (m.store.canBroadcastVideo || m.videoEnabled)
              action(
                m.videoEnabled ? Icons.videocam : Icons.videocam_off,
                'Camera',
                (operationBusy || m.controlsBusy)
                    ? null
                    : () => run(toggleCamera),
                active: m.videoEnabled,
              ),
            if (m.videoEnabled &&
                CallDevicePolicy.current.cameraSelection &&
                m.store.canSpeak)
              CallActionControl(
                icon: Icons.cameraswitch,
                label: AppLocalizations.of(
                  context,
                ).t(AppStringKeys.callSelectCamera),
                onPressed: operationBusy || m.controlsBusy
                    ? null
                    : () => run(chooseCamera),
              ),
            if (m.videoEnabled && CallDevicePolicy.current.cameraFlip)
              action(
                Icons.cameraswitch,
                'Camera',
                (operationBusy || m.controlsBusy)
                    ? null
                    : () => run(m.switchCamera),
              ),
            if (CallDevicePolicy.current.screenSharing &&
                (m.store.canBroadcastVideo || canStopSharing))
              CallActionControl(
                icon: canStopSharing
                    ? Icons.stop_screen_share
                    : Icons.screen_share,
                label: canStopSharing
                    ? AppLocalizations.of(
                        context,
                      ).t(AppStringKeys.callStopScreenShare)
                    : gc(context, 'Screen'),
                onPressed: canStopSharing
                    ? shareScreen
                    : (operationBusy || m.controlsBusy)
                    ? null
                    : () => run(shareScreen),
                active: canStopSharing,
              ),
          ],
          if (CallDevicePolicy.current.mobile)
            action(
              m.speaker ? Icons.volume_up : Icons.headphones,
              'Speaker',
              (operationBusy || m.controlsBusy)
                  ? null
                  : () => run(() => m.setSpeaker(!m.speaker)),
              active: m.speaker,
            ),
          action(
            Icons.call_end,
            'Leave',
            () => leaveGroupCallFromUi(context, m),
            danger: true,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        m.expanded = false;
        m.changed();
      }
    },
    child: Material(
      type: MaterialType.transparency,
      child: NavoGlassScaffold(
        appBar: NavoGlassAppBar(
          title: Text(
            m.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          leading: NavoGlassIconButton(
            icon: const Icon(NavoGlyph.chevronDown),
            semanticLabel: gc(context, 'Minimize'),
            onPressed: () {
              m.expanded = false;
              m.changed();
            },
          ),
          actions: [
            NavoGlassIconButton(
              semanticLabel: gc(
                context,
                _participantsVisible ? 'HideParticipants' : 'ShowParticipants',
              ),
              icon: Icon(
                _participantsVisible ? NavoGlyph.usersSolid : NavoGlyph.users,
              ),
              onPressed: () =>
                  setState(() => _showParticipants = !_participantsVisible),
            ),
            GlassPopupMenu<String>(
              onSelected: (value) => run(() => manage(value)),
              trigger: const AppIcon(HeroAppIcons.ellipsisVertical),
              tooltip: gc(context, 'Manage'),
              items: [
                NavoMenuItem<String>(
                  value: 'link',
                  title: gc(context, 'CopyLink'),
                ),
                if (m.store.canManage) ...[
                  NavoMenuItem<String>(
                    value: 'invite',
                    title: gc(context, 'Invite'),
                  ),
                  NavoMenuItem<String>(
                    value: 'title',
                    title: gc(context, 'Title'),
                  ),
                  if (m.store.call.boolean(
                        'can_toggle_mute_new_participants',
                      ) ==
                      true)
                    NavoMenuItem<String>(
                      value: 'muteNew',
                      title: gc(context, 'MuteNew'),
                    ),
                  NavoMenuItem<String>(
                    value: 'record',
                    title: gc(context, 'Record'),
                  ),
                  NavoMenuItem<String>(
                    value: 'end',
                    title: gc(context, 'EndAll'),
                  ),
                ],
              ],
            ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final desktopSidePanel =
                  constraints.maxWidth >= 800 && _hasVisual;
              return Column(
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 7,
                        horizontal: 16,
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(gc(context, 'Phase_${m.phase.name}')),
                          if ((m.store.call.integer('record_duration') ?? 0) >
                              0)
                            Text(
                              gc(context, 'Recording'),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          if (m.error.isNotEmpty)
                            Text(
                              gc(context, 'Error_${m.error}'),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: desktopSidePanel
                          ? Row(
                              children: [
                                Expanded(child: _videoStage()),
                                if (_participantsVisible) ...[
                                  const SizedBox(width: 12),
                                  SizedBox(
                                    width: 290,
                                    child: _participantPanel(),
                                  ),
                                ],
                              ],
                            )
                          : Column(
                              children: [
                                if (!_hasVisual)
                                  SizedBox(
                                    height: (constraints.maxHeight * .22).clamp(
                                      72.0,
                                      150.0,
                                    ),
                                    child: _videoStage(),
                                  ),
                                if (_hasVisual)
                                  Expanded(
                                    flex: _participantsVisible ? 4 : 1,
                                    child: _videoStage(),
                                  ),
                                if (_hasVisual && _participantsVisible)
                                  const SizedBox(height: 8),
                                if (_participantsVisible)
                                  Expanded(
                                    flex: _hasVisual ? 3 : 1,
                                    child: _participantPanel(),
                                  ),
                              ],
                            ),
                    ),
                  ),
                  if (operationBusy)
                    Semantics(
                      liveRegion: true,
                      child: Text(gc(context, 'Processing')),
                    ),
                  _controlBar(),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _GroupCallTextInputDialog extends StatefulWidget {
  const _GroupCallTextInputDialog({required this.label, required this.initial});
  final String label;
  final String initial;

  @override
  State<_GroupCallTextInputDialog> createState() =>
      _GroupCallTextInputDialogState();
}

class _GroupCallTextInputDialogState extends State<_GroupCallTextInputDialog> {
  late final controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    // Navigator.pop completes before the route's exit animation finishes.
    // The TextField must keep its controller until its subtree is unmounted.
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NavoGlassDialog(
    title: Text(gc(context, widget.label)),
    content: TextField(controller: controller, maxLength: 64),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(gc(context, 'Cancel')),
      ),
      NavoGlassButton(
        prominent: true,
        onPressed: () => Navigator.pop(context, controller.text.trim()),
        child: Text(gc(context, 'Continue')),
      ),
    ],
  );
}

class ChatGroupCallBanner extends StatefulWidget {
  const ChatGroupCallBanner({
    super.key,
    required this.chatId,
    this.tdClient,
    this.dismissalStore,
  });
  final int chatId;
  @visibleForTesting
  final TdClient? tdClient;
  @visibleForTesting
  final GroupCallBannerDismissalStore? dismissalStore;
  @override
  State<ChatGroupCallBanner> createState() => _ChatGroupCallBannerState();
}

@visibleForTesting
int? endedGroupCallIdFromUpdate(Map<String, dynamic> update) {
  if (update.type != 'updateGroupCall') return null;
  final call = update.obj('group_call');
  if (call == null || call.boolean('is_active') != false) return null;
  final scheduledStart = call.integer('scheduled_start_date') ?? 0;
  // Scheduled calls remain valid until an administrator starts or cancels
  // them, even after the scheduled time. Cancellation is followed by the
  // chat-level update that removes the group call ID.
  return scheduledStart == 0 ? call.integer('id') : null;
}

@visibleForTesting
int reduceChatGroupCallBannerCallId({
  required int currentCallId,
  required int chatId,
  required Map<String, dynamic> update,
}) {
  switch (update.type) {
    case 'updateChatVideoChat':
      if (update.int64('chat_id') != chatId) return currentCallId;
      return update.obj('video_chat')?.integer('group_call_id') ?? 0;
    case 'updateGroupCall':
      return endedGroupCallIdFromUpdate(update) == currentCallId
          ? 0
          : currentCallId;
    default:
      return currentCallId;
  }
}

class _ChatGroupCallBannerState extends State<ChatGroupCallBanner> {
  StreamSubscription<TdScopedUpdate>? sub;
  StreamSubscription<int>? accountSub;
  int callId = 0;
  int? _ownerSlot;
  int? _ownerClient;
  bool? _hasParticipants;
  Map<String, dynamic>? _call;
  bool _preferencesReady = false;
  late GroupCallBannerDismissalStore _dismissals;
  int _generation = 0;
  int _revision = 0;
  int _activityRevision = 0;
  int _callRevision = 0;
  final _requestedDetails = <int>{};
  TdClient get td => widget.tdClient ?? TdClient.shared;

  @override
  void initState() {
    super.initState();
    _listenDismissals();
    _start();
  }

  void _listenDismissals() {
    _dismissals = widget.dismissalStore ?? GroupCallBannerDismissalStore.shared;
    _dismissals.addListener(_onDismissal);
    accountSub = td.onActiveClientChanged.listen((_) {
      sub?.cancel();
      callId = 0;
      _call = null;
      _hasParticipants = null;
      _requestedDetails.clear();
      _generation++;
      _ownerSlot = null;
      _ownerClient = null;
      // The departing page must not query its chat under the newly selected
      // account. A parent/widget update binds the next intended owner.
      if (mounted) setState(() {});
    });
  }

  void _onDismissal() {
    if (mounted) setState(() {});
  }

  int get _uniqueId => _call?.int64('unique_id') ?? 0;
  bool get _isDismissed =>
      _ownerSlot != null &&
      _uniqueId != 0 &&
      _dismissals.contains(_ownerSlot!, widget.chatId, _uniqueId);

  Future<void> _dismissCurrentCall() async {
    final slot = _ownerSlot, client = _ownerClient;
    final unique = _uniqueId;
    if (slot == null ||
        client == null ||
        unique == 0 ||
        !td.isClientActiveForSlot(slot, client))
      return;
    try {
      await _dismissals.dismiss(slot, widget.chatId, unique);
    } catch (error) {
      debugPrint(
        'Saving group call banner preference failed (${error.runtimeType})',
      );
      if (mounted && td.isClientActiveForSlot(slot, client)) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
  }

  @override
  void didUpdateWidget(ChatGroupCallBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId == widget.chatId &&
        oldWidget.tdClient == widget.tdClient &&
        oldWidget.dismissalStore == widget.dismissalStore &&
        _ownerSlot == td.activeSlot &&
        _ownerClient == td.clientId(td.activeSlot))
      return;
    sub?.cancel();
    accountSub?.cancel();
    _dismissals.removeListener(_onDismissal);
    _listenDismissals();
    callId = 0;
    _call = null;
    _hasParticipants = null;
    _requestedDetails.clear();
    _start();
  }

  void _start() {
    final slot = td.activeSlot, client = td.clientId(td.activeSlot);
    _ownerSlot = slot;
    _ownerClient = client;
    _preferencesReady = false;
    final generation = ++_generation;
    if (client == null) return;
    bool current() =>
        mounted &&
        generation == _generation &&
        td.isClientActiveForSlot(slot, client);
    unawaited(() async {
      try {
        await _dismissals.load(slot);
      } catch (error) {
        debugPrint(
          'Loading group call banner preference failed (${error.runtimeType})',
        );
      }
      if (current()) setState(() => _preferencesReady = true);
    }());

    void applyCall(Map<String, dynamic> value, {required bool live}) {
      if (!current() || value.integer('id') != callId) return;
      setState(() {
        _call = Map.of(value);
        if (live && value.containsKey('participant_count')) {
          _hasParticipants = (value.integer('participant_count') ?? 0) > 0;
          _activityRevision++;
        }
        if (td.isGroupCallEnded(callId, clientId: client)) callId = 0;
      });
    }

    Future<void> details(int id) async {
      if (id == 0 ||
          td.isGroupCallEnded(id, clientId: client) ||
          !_requestedDetails.add(id))
        return;
      final revision = _activityRevision;
      final callRevision = _callRevision;
      try {
        final value = await td.queryTo({
          '@type': 'getGroupCall',
          'group_call_id': id,
        }, client);
        if (!current() || callId != id || callRevision != _callRevision) return;
        // Query metadata may supplement the chat state. It cannot overwrite a
        // newer participant update, or a known chat-level empty/nonempty flag.
        applyCall(
          value,
          live:
              revision == _activityRevision &&
              (_hasParticipants == null ||
                  value.integer('participant_count') == 0),
        );
      } catch (_) {
        /* No polling/retry loop; a later update can resolve it. */
      }
    }

    void applyVideo(Map<String, dynamic>? video) {
      if (!current()) return;
      final id = video?.integer('group_call_id') ?? 0;
      final next = td.isGroupCallEnded(id, clientId: client) ? 0 : id;
      setState(() {
        if (next != callId) {
          _call = null;
          _hasParticipants = null;
        }
        callId = next;
        if (video?.containsKey('has_participants') == true) {
          _hasParticipants = video!.boolean('has_participants');
          _activityRevision++;
        }
      });
      if (callId != 0) unawaited(details(callId));
    }

    sub = td.subscribeAll().listen((event) {
      if (!current() || event.slot != slot || event.clientId != client) return;
      if (event.update.type == 'updateChatVideoChat' &&
          event.update.int64('chat_id') == widget.chatId) {
        _revision++;
        applyVideo(event.update.obj('video_chat'));
      } else if (event.update.type == 'updateNewChat' &&
          event.update.obj('chat')?.int64('id') == widget.chatId) {
        _revision++;
        applyVideo(event.update.obj('chat')?.obj('video_chat'));
      } else if (event.update.type == 'updateGroupCall' &&
          event.update.obj('group_call')?.integer('id') == callId) {
        _revision++;
        _callRevision++;
        applyCall(event.update.obj('group_call')!, live: true);
      }
    });
    final revision = _revision;
    unawaited(() async {
      try {
        final chat = await td.queryTo({
          '@type': 'getChat',
          'chat_id': widget.chatId,
        }, client);
        if (!current() || revision != _revision) return;
        applyVideo(chat.obj('video_chat'));
      } catch (_) {
        /* Subscription updates remain active. */
      }
    }());
  }

  @override
  void dispose() {
    _generation++;
    _dismissals.removeListener(_onDismissal);
    sub?.cancel();
    accountSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible =
        _preferencesReady &&
        _uniqueId != 0 &&
        !_isDismissed &&
        _ownerSlot != null &&
        _ownerClient != null &&
        td.isClientActiveForSlot(_ownerSlot!, _ownerClient!) &&
        shouldShowGroupCallBanner(
          callId: callId,
          hasParticipants: _hasParticipants,
          call: _call,
        );
    if (!visible) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: NavoGlassCard(
        padding: EdgeInsets.zero,
        semantic: GlassSemantic.control,
        child: ListTile(
          key: const ValueKey('chat-group-call-banner'),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          dense: true,
          leading: const Icon(Icons.video_call_rounded),
          title: Text(gc(context, 'ActiveBanner')),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(NavoGlyph.next(context)),
              NavoGlassIconButton.compact(
                key: const ValueKey('dismiss-chat-group-call-banner'),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: const Icon(NavoGlyph.xmark, size: 20),
                onPressed: _dismissCurrentCall,
              ),
            ],
          ),
          onTap: () => openGroupCall(context, widget.chatId),
        ),
      ),
    );
  }
}
