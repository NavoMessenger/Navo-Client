import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../app/navo_router.dart';
import '../../summary/summary_controller.dart';
import '../../components/confirm_dialog.dart';
import '../../components/toast.dart';
import '../smart_reply/smart_reply_controller.dart';
import 'settings.dart';
import 'preferences.dart';
import 'reply_editor.dart';

String modeLabel(SmartReplyBehavior v) => switch (v) {
  SmartReplyBehavior.off => tgText('手动', 'Manual'),
  SmartReplyBehavior.suggest => tgText('自动建议', 'Suggest'),
  SmartReplyBehavior.fixed => tgText('固定回复', 'Fixed reply'),
  SmartReplyBehavior.auto => tgText('自动发送', 'Auto-send'),
};
String? _replyNotice(SmartReplyController smart, int chat) {
  return switch (smart.issueFor(chat)) {
    null => null,
    'checking' => tgText('正在检查新消息…', 'Checking the new message…'),
    'generating' => tgText('正在生成回复…', 'Generating a reply…'),
    'sending' => tgText('正在提交回复…', 'Sending a reply…'),
    'excluded' => tgText(
      '已跳过上条消息。仅处理可用的普通文字，受保护、即将过期或敏感的内容会跳过。',
      'Skipped the last message. Protected, expiring and sensitive content is excluded.',
    ),
    'source' => tgText(
      '上条消息已变化或不可复制。',
      'The last message changed or cannot be copied.',
    ),
    'device' => tgText(
      '上次未能确认执行设备，请重新选择回复方式。',
      'Could not confirm the reply device. Select a reply mode again.',
    ),
    'delivery' => tgText(
      '上次发送失败，请检查网络和发言权限。',
      'Last send failed. Check your connection and posting permissions.',
    ),
    'auth' || 'model_not_found' || 'not_configured' => tgText(
      '上次调用失败，请检查个人账号和回复模型。',
      'Check the account and reply model before retrying.',
    ),
    'quota' || 'rate_limited' => tgText(
      '上次调用受限，请检查个人额度或稍后再试。',
      'Check your model quota or try again later.',
    ),
    _ => tgText(
      '上次生成失败，请检查网络和回复模型。',
      'Generation failed. Check your network and reply model.',
    ),
  };
}

Future<void> chooseReplyMode(BuildContext context, int chat) async {
  final s = context.read<SummaryController>();
  final smart = context.read<SmartReplyController>();
  final gen = s.generation;
  bool current() => context.mounted && gen == s.generation;
  final selected = smart.documentsFor(chat);
  final docs = smart.knowledgeBase.docs;
  final choice = await showGlassSheet<SmartReplyBehavior>(
    context: context,
    showDragHandle: true,
    scrollMode: OverlayScrollMode.content,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) => ListenableBuilder(
        listenable: smart,
        builder: (ctx, _) => ListView(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                tgText('本聊天的回复方式', 'Replies in this chat'),
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            if (_replyNotice(smart, chat) case final notice?)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(notice),
              ),
            for (final v in SmartReplyBehavior.values)
              ListTile(
                title: Text(modeLabel(v)),
                subtitle: Text(switch (v) {
                  SmartReplyBehavior.off => tgText(
                    '不自动回复',
                    'No automatic replies',
                  ),
                  SmartReplyBehavior.fixed => tgText(
                    '自动发送你写好的文字 · 不使用模型额度',
                    'Auto-send your own text · no model usage',
                  ),
                  SmartReplyBehavior.suggest => tgText(
                    '使用个人模型生成草稿，由你决定是否发送',
                    'Draft with your model. You decide when to send.',
                  ),
                  SmartReplyBehavior.auto => tgText(
                    '开启后自动发送 · 每 45 秒最多一次 · 使用个人额度',
                    'Enable auto-send using your quota. At most once per 45 seconds.',
                  ),
                }),
                selected: v == smart.behaviorFor(chat),
                trailing: v == smart.behaviorFor(chat)
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(ctx, v),
              ),
            ListTile(
              subtitle: Text(
                tgText(
                  '仅处理真人私信、群内 @我 或回复我的新消息。应用挂起或离线时不补发。模型：${displayModel(s.telegram.model(TelegramTask.reply))}',
                  'Only new private messages, mentions and replies to you. No catch-up while suspended or offline. Model: ${displayModel(s.telegram.model(TelegramTask.reply))}',
                ),
              ),
            ),
            if (docs.isNotEmpty)
              ExpansionTile(
                title: Text(
                  tgText(
                    '允许使用的资料 · ${selected.length}',
                    'Shared documents · ${selected.length}',
                  ),
                ),
                children: [
                  for (final d in docs)
                    CheckboxListTile(
                      title: Text(d.name),
                      value: selected.contains(d.id),
                      onChanged: (v) => refresh(() {
                        if (v == true) {
                          selected.add(d.id);
                        } else {
                          selected.remove(d.id);
                        }
                      }),
                    ),
                ],
              ),
          ],
        ),
      ),
    ),
  );
  if (!current() || choice == null) return;
  if (choice == SmartReplyBehavior.off) {
    await smart.setBehavior(chat, choice);
    if (current())
      showToast(context, tgText('已关闭本聊天自动回复', 'Automatic replies turned off'));
    return;
  }
  final fixed = choice == SmartReplyBehavior.fixed;
  final initialRevision = s.telegram.revision;
  String text = '';
  if (fixed) {
    final edited = await editOwnReply(context, s, fixed: smart.fixedText(chat));
    if (!current() || edited == null || initialRevision != s.telegram.revision)
      return;
    text = edited;
  }
  if (!fixed && !await prepareOwnWriting(context, s, current)) return;
  if (!current()) return;
  if (choice == SmartReplyBehavior.suggest) {
    await smart.setBehavior(chat, choice, documents: selected);
    if (current())
      showToast(context, tgText('已开启回复建议', 'Reply suggestions enabled'));
    return;
  }
  final status = await replyDeviceStatus(context, current);
  if (status == null || !current()) return;
  if (s.aiRequestsPaused) {
    await NavoRouter.pushPage<void>(context, const TelegramSettingsPage());
    if (!current() || s.aiRequestsPaused) return;
  }
  try {
    if (!await activateDevice(context, s, status, current) || !current())
      return;
  } catch (e) {
    if (current()) showToast(context, deviceError(e));
    return;
  }
  if (fixed) {
    final revision = s.telegram.revision;
    if (!await confirmDialog(
          context,
          title: tgText('开启固定回复？', 'Enable fixed reply?'),
          message:
              '$text\n\n' +
              tgText(
                '将直接代你发送给本聊天的新私信，或群内 @你、回复你的人。每个聊天或话题 10 分钟内最多一次。仅在本机运行，离线不补发。',
                'Sent automatically for new private messages, group mentions and replies to you. At most once per chat or topic in 10 minutes. No offline catch-up.',
              ),
          confirmText: tgText('开启并自动发送', 'Enable auto-send'),
        ) ||
        !current() ||
        revision != s.telegram.revision)
      return;
    await smart.setBehavior(chat, choice, fixed: text);
    if (current()) showToast(context, tgText('已开启固定回复', 'Fixed reply enabled'));
    return;
  }
  if (current()) {
    await smart.setBehavior(chat, choice, documents: selected);
    if (current()) showToast(context, modeLabel(choice));
  }
}
