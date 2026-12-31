import 'dart:async';
import 'package:flutter/material.dart';
import 'package:Kelivo/navo/ai_device_check.dart';
import 'package:provider/provider.dart';
import '../../app/navo_router.dart';
import '../../summary/summary_controller.dart';
import '../../components/confirm_dialog.dart';
import '../../components/toast.dart';
import '../smart_reply/smart_reply_controller.dart';
import 'settings.dart';
import 'preferences.dart';
import 'reply_editor.dart';
import 'runtime.dart';

String modeLabel(SmartReplyBehavior v) => switch (v) {
  SmartReplyBehavior.off => tgText('手动', 'Manual'),
  SmartReplyBehavior.suggest => tgText('自动建议', 'Suggest'),
  SmartReplyBehavior.fixed => tgText('固定回复', 'Fixed reply'),
  SmartReplyBehavior.auto => tgText('自动发送', 'Auto-send'),
};
String? smartReplyNotice(SmartReplyController smart, int chat) {
  return switch (smart.issueFor(chat)) {
    'fixed_cooldown' => tgText(
      '上条消息在固定回复的 10 分钟间隔内，已跳过。',
      'The last message was skipped during the 10-minute fixed reply interval.',
    ),
    'cooldown' => tgText(
      '上条消息在 45 秒回复间隔内，已跳过。',
      'The last message was skipped during the 45-second reply interval.',
    ),
    'protected' => tgText(
      '本群开启了内容保护，已跳过自动回复。',
      'Automatic replies are unavailable in protected chats.',
    ),
    'busy' => tgText(
      '有其他回复正在处理，已跳过上条消息。',
      'Skipped the last message while other replies were in progress.',
    ),
    null when smart.suggestionsFor(chat).isNotEmpty => tgText(
      '已生成建议，可在原消息所在的聊天或话题中点「使用此稿」。',
      'A suggestion is ready. Use it in the original chat or topic.',
    ),
    null when chat < 0 && smart.behaviorFor(chat) != SmartReplyBehavior.off =>
      tgText(
        '等待新消息。群里仅处理其他成员 @ 你或直接回复你的消息。',
        'Waiting for a new mention or a direct reply to your message.',
      ),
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
    'timeout' => tgText(
      '回复模型超时，已停止本次生成。',
      'The reply model timed out. Generation stopped.',
    ),
    'empty' => tgText(
      '模型未返回回复文字，请检查回复模型。',
      'No reply text was returned. Check your reply model.',
    ),
    'network' => tgText(
      '连接回复模型失败，请检查网络。',
      'Could not reach the reply model. Check your connection.',
    ),
    'device' => tgText(
      '上次未能确认执行设备，请重新选择回复方式。',
      'Could not confirm the reply device. Select a reply mode again.',
    ),
    'delivery' => tgText(
      '上次发送失败，请检查网络和发言权限。',
      'Last send failed. Check your connection and posting permissions.',
    ),
    'model_not_found' || 'not_configured' => tgText(
      '原回复模型已不可用，请重新选择。',
      'Your previous reply model is unavailable. Choose a model.',
    ),
    'auth' => tgText(
      '上次调用失败，请检查 API 凭据或登录状态。',
      'Check your API credentials or sign-in status.',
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

bool replyNeedsModel(String? issue) =>
    issue == 'model_not_found' || issue == 'not_configured';

/// Resolve a saved model against the live subscription list, including the
/// login session. Never silently use a different account or a paid API key.
Future<bool> ensureReplyModel(BuildContext context) async {
  final owner = context.read<SummaryController>();
  final generation = owner.generation;
  final slot = owner.accountScope.revision;
  bool sameAccount() =>
      context.mounted &&
      owner.generation == generation &&
      owner.accountScope.revision == slot;
  if (!owner.isConfigured) {
    return prepareOwnWriting(
      context,
      owner,
      sameAccount,
      task: TelegramTask.reply,
    );
  }
  final revision = owner.telegram.revision;
  bool current() =>
      sameAccount() &&
      owner.telegram.revision == revision &&
      owner.isConfigured;
  if (!current()) return false;
  try {
    final list = await TelegramRuntime.load(owner);
    if (!current()) return false;
    final saved = owner.telegram.model(TelegramTask.reply);
    if (saved != null && list.any(saved.matches)) return true;
    if (list.isEmpty) {
      if (context.mounted) await configureAiModels(context);
      return false;
    }
    final options = [
      ...list.where((m) => m.provider == saved?.provider && m.id == saved?.id),
      ...list.where((m) => m.provider != saved?.provider || m.id != saved?.id),
    ];
    final isDefault = owner.telegram.overrideFor(TelegramTask.reply) == null;
    final choice = await showGlassSheet<TaskModel>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(
              isDefault
                  ? tgText(
                      '重新选择 Telegram 默认模型',
                      'Choose a new Telegram default',
                    )
                  : tgText('重新选择回复模型', 'Choose a new reply model'),
            ),
            subtitle: Text(
              tgText(
                '已开启的自动建议将使用所选模型处理新消息。自动发送需重新开启。更换账号后需重新选择资料。',
                'Existing suggestions will use this model for new messages. Re-enable automatic sending separately. Select documents again after an account change.',
              ),
            ),
          ),
          for (final model in options)
            ListTile(
              title: Text(model.id),
              subtitle: Text(model.label),
              onTap: () => Navigator.pop(ctx, model),
            ),
        ],
      ),
    );
    if (choice == null || !current()) return false;
    final fresh = await TelegramRuntime.load(owner);
    if (!current() || !fresh.any(choice.matches)) return false;
    await owner.telegram.repairReplyModel(choice);
    return context.mounted &&
        owner.accountScope.revision == slot &&
        owner.generation == generation &&
        owner.isConfigured &&
        owner.telegram.model(TelegramTask.reply)?.matches(choice) == true;
  } catch (_) {
    if (current())
      showToast(
        context,
        tgText('无法载入模型，请稍后重试。', 'Could not load models. Try again later.'),
      );
    return false;
  }
}

Future<void> reconnectReplyModel(BuildContext context, int chat) async {
  final smart = context.read<SmartReplyController>();
  if (!await ensureReplyModel(context) || !context.mounted) return;
  if (replyNeedsModel(smart.issueFor(chat))) smart.dismissIssue(chat);
  showToast(
    context,
    smart.behaviorFor(chat) == SmartReplyBehavior.suggest
        ? tgText(
            '模型已连接，下一条新消息将生成建议。',
            'Model connected. Suggestions resume with the next message.',
          )
        : tgText(
            '模型已连接，请重新选择回复方式。',
            'Model connected. Select a reply mode again.',
          ),
  );
}

Future<void> chooseReplyMode(BuildContext context, int chat) async {
  final s = context.read<SummaryController>();
  final smart = context.read<SmartReplyController>();
  if (chat < 0) aiStep(AiStep.settingsOpened);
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
            if (smartReplyNotice(smart, chat) case final notice?)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(notice),
                trailing: replyNeedsModel(smart.issueFor(chat))
                    ? TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          unawaited(reconnectReplyModel(context, chat));
                        },
                        child: Text(tgText('选择模型', 'Choose model')),
                      )
                    : null,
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
  if (!fixed &&
      !s.isConfigured &&
      !await prepareOwnWriting(context, s, current, task: TelegramTask.reply))
    return;
  if (!fixed && current() && s.integrated) {
    final before = s.telegram.model(TelegramTask.reply);
    if (!await ensureReplyModel(context) || !current()) return;
    final next = s.telegram.model(TelegramTask.reply);
    if (before?.identity != next?.identity ||
        before?.provider != next?.provider) {
      selected.clear();
    }
  }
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
