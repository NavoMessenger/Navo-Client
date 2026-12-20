//
//  scheduled_messages_sheet.dart
//
//  Lists TDLib scheduled messages; cancel / reschedule.
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../theme/glass_surface_style.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

Future<void> showScheduledMessagesSheet(
  BuildContext context, {
  required int chatId,
}) {
  return showAdaptiveSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ScheduledMessagesSheet(chatId: chatId),
  );
}

class _CloudItem {
  const _CloudItem({required this.message, required this.sendAt});
  final ChatMessage message;
  final DateTime sendAt;
}

class _ScheduledMessagesSheet extends StatefulWidget {
  const _ScheduledMessagesSheet({required this.chatId});

  final int chatId;

  @override
  State<_ScheduledMessagesSheet> createState() =>
      _ScheduledMessagesSheetState();
}

class _ScheduledMessagesSheetState extends State<_ScheduledMessagesSheet> {
  var _loading = true;
  var _loadFailed = false;
  List<_CloudItem> _cloud = const [];
  final Set<int> _cancelling = {};
  late final StreamSubscription<Map<String, dynamic>> _updateSubscription;
  Timer? _reloadTimer;

  @override
  void initState() {
    super.initState();
    _updateSubscription = TdClient.shared.subscribe().listen(_handleUpdate);
    unawaited(_reload());
  }

  @override
  void dispose() {
    _reloadTimer?.cancel();
    unawaited(_updateSubscription.cancel());
    super.dispose();
  }

  void _handleUpdate(Map<String, dynamic> update) {
    final type = update.type;
    final message = update.obj('message');
    final chatId = update.int64('chat_id') ?? message?.int64('chat_id');
    if (chatId != widget.chatId) return;

    final isRelevant =
        type == 'updateDeleteMessages' ||
        type == 'updateMessageContent' ||
        type == 'updateMessageSendSucceeded' ||
        type == 'updateMessageSendFailed' ||
        (type == 'updateNewMessage' &&
            message?.obj('scheduling_state') != null);
    if (!isRelevant) return;

    _reloadTimer?.cancel();
    _reloadTimer = Timer(
      const Duration(milliseconds: 180),
      () => unawaited(_reload(showLoading: false)),
    );
  }

  Future<void> _reload({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      final res = await TdClient.shared.query({
        '@type': 'getChatScheduledMessages',
        'chat_id': widget.chatId,
      });
      final raw = res.objects('messages') ?? const <Map<String, dynamic>>[];
      final cloud = <_CloudItem>[];
      for (final m in raw) {
        final parsed = TDParse.message(m);
        if (parsed == null) continue;
        final state = m.obj('scheduling_state');
        final sendDate = state?.integer('send_date') ?? parsed.date;
        cloud.add(
          _CloudItem(
            message: parsed,
            sendAt: DateTime.fromMillisecondsSinceEpoch(sendDate * 1000),
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _cloud = cloud;
        _loading = false;
        _loadFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _cancelCloud(_CloudItem item) async {
    final id = item.message.id;
    if (_cancelling.contains(id)) return;
    setState(() => _cancelling.add(id));
    try {
      await TdClient.shared.query({
        '@type': 'deleteMessages',
        'chat_id': widget.chatId,
        'message_ids': [id],
        'revoke': true,
      });
      if (!mounted) return;
      setState(() {
        _cancelling.remove(id);
        _cloud = _cloud.where((e) => e.message.id != id).toList();
      });
      showToast(context, AppStringKeys.composerScheduleCancelled);
      unawaited(_reload(showLoading: false));
    } catch (error) {
      if (!mounted) return;
      setState(() => _cancelling.remove(id));
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatDeleteActionsFailed, {
          'value1': error.toString(),
        }),
      );
    }
  }

  Future<void> _rescheduleCloud(_CloudItem item) async {
    DateTime minuteFloor(DateTime d) =>
        DateTime(d.year, d.month, d.day, d.hour, d.minute);
    final min = minuteFloor(DateTime.now()).add(const Duration(minutes: 1));
    var picked = minuteFloor(item.sendAt);
    if (picked.isBefore(min)) picked = min;
    final ok = await showGlassSheet<bool>(
      context: context,
      builder: (ctx) {
        final c = ctx.colors;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            16 + MediaQuery.paddingOf(ctx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                AppStrings.t(AppStringKeys.composerScheduleReschedule),
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              SizedBox(
                height: 200,
                child: CupertinoDatePicker(
                  initialDateTime: picked.isBefore(min) ? min : picked,
                  minimumDate: min,
                  use24hFormat: true,
                  onDateTimeChanged: (v) {
                    final next = minuteFloor(v);
                    picked = next.isBefore(min) ? min : next;
                  },
                ),
              ),
              NavoGlassButton(
                prominent: true,
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  AppStrings.t(AppStringKeys.composerScheduleConfirm),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (ok != true || !mounted) return;
    try {
      await TdClient.shared.query({
        '@type': 'editMessageSchedulingState',
        'chat_id': widget.chatId,
        'message_id': item.message.id,
        'scheduling_state': {
          '@type': 'messageSchedulingStateSendAtDate',
          'send_date': picked.millisecondsSinceEpoch ~/ 1000,
        },
      });
      unawaited(_reload(showLoading: false));
      if (mounted) showToast(context, AppStringKeys.composerScheduleSet);
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.composerScheduleFailed, {'value1': '$e'}),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final isDesktop = isDesktopPlatform;
    final fmt = DateFormat('MM-dd HH:mm');
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * (isDesktop ? 0.7 : 0.65),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isDesktop) ...[
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: c.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
          Padding(
            padding: EdgeInsets.fromLTRB(20, isDesktop ? 20 : 16, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                AppStrings.t(AppStringKeys.composerScheduledMessages),
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (_loadFailed && _cloud.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              child: Column(
                children: [
                  Text(
                    AppStrings.t(AppStringKeys.groupManagementLoadFailed),
                    style: AppTextStyle.body(c.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: _reload,
                    child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
                  ),
                ],
              ),
            )
          else if (_cloud.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
              child: Text(
                AppStrings.t(AppStringKeys.composerScheduledEmpty),
                style: AppTextStyle.body(c.textSecondary),
              ),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.fromLTRB(12, 4, 12, 16 + bottom),
                children: [
                  for (final item in _cloud) ...[
                    glassPanel(
                      context,
                      semantic: GlassSemantic.card,
                      margin: const EdgeInsets.only(bottom: 8),
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        title: Text(
                          item.message.text.trim().isEmpty
                              ? (item.message.contentType ??
                                    AppStrings.t(
                                      AppStringKeys
                                          .chatSearchMessageResultLabel,
                                    ))
                              : item.message.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.body(c.textPrimary),
                        ),
                        subtitle: Text(
                          fmt.format(item.sendAt),
                          style: AppTextStyle.footnote(c.textSecondary),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () =>
                                  unawaited(_rescheduleCloud(item)),
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.composerScheduleReschedule,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _cancelling.contains(item.message.id)
                                  ? null
                                  : () => unawaited(_cancelCloud(item)),
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.downloadManagerCancel,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
