import '../../components/confirm_dialog.dart';
import '../../app/navo_router.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../components/navo_glass_components.dart';
import '../../components/page_layout.dart';
import '../../components/ui_components.dart';
import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../summary/summary_controller.dart';
import '../../summary/summary_settings_view.dart';
import '../ai_assistant_view.dart';
import '../smart_reply/smart_reply_settings_view.dart';
import 'preferences.dart';
import 'runtime.dart';
import 'coordination.dart';
import '../../resource/owner_binding_sheet.dart';
import 'records.dart';

String tgText(String zh, String en) =>
    AppStrings.currentLocaleKey.startsWith('zh') ? zh : en;
String taskName(TelegramTask t) => switch (t) {
  TelegramTask.summary => tgText('聊天总结', 'Summaries'),
  TelegramTask.briefing => tgText('未读简报', 'Unread briefings'),
  TelegramTask.draft => tgText('回复拟稿与润色', 'Drafts and rewrites'),
  TelegramTask.reply => tgText('智能回复', 'Smart replies'),
  TelegramTask.search => tgText('搜索分析', 'Search analysis'),
  TelegramTask.tools => tgText('聊天工具', 'Chat tools'),
  TelegramTask.badge => tgText('徽章创作', 'Badge creation'),
  TelegramTask.translate => tgText('AI 翻译', 'AI translation'),
};
String displayModel(TaskModel? model) => model == null
    ? tgText('选择模型', 'Choose model')
    : '${model.label} · ${model.id}';

String deviceError(Object e) => switch (e is StateError ? e.message : '') {
  'identity_required' || 'telegram-ai: HTTP 403' => tgText(
    '请先验证当前 Telegram 账号。',
    'Verify this Telegram account first.',
  ),
  'device_required' => tgText(
    '设备注册失败，请联网后重试。',
    'Device registration failed. Reconnect and retry.',
  ),
  'unverified_action' => tgText(
    '执行设备已变化或失效，请重新核对。',
    'Check the reply device again.',
  ),
  'account_changed' => tgText(
    '账号已切换，请重新打开。',
    'Account changed. Reopen this page.',
  ),
  _ => tgText(
    '暂时无法连接设备服务，请稍后重试。',
    'Device service unavailable. Try again later.',
  ),
};
Future<Map<String, dynamic>?> replyDeviceStatus(
  BuildContext context,
  bool Function() current,
) async {
  Future<Map<String, dynamic>> read() => ExecutionDevice.request('status');
  try {
    try {
      return await read();
    } on StateError catch (e) {
      if (!['identity_required', 'telegram-ai: HTTP 403'].contains(e.message))
        rethrow;
      if (!current() ||
          !await confirmDialog(
            context,
            title: tgText('验证 Telegram 账号', 'Verify Telegram account'),
            message: tgText(
              '通过验证机器人确认当前账号，确保只有指定设备能自动发送。验证服务不接收聊天正文。',
              'Verify with the bot to manage your reply device. Verification does not send chat text.',
            ),
            confirmText: tgText('开始验证', 'Verify'),
          ) ||
          !current())
        return null;
      if (await showTelegramIdentityBindingSheet(context) != true || !current())
        return null;
      return await read();
    }
  } catch (e) {
    if (current()) showToast(context, deviceError(e));
    return null;
  }
}

Future<bool> activateDevice(
  BuildContext context,
  SummaryController s,
  Map<String, dynamic> status,
  bool Function() current,
) async {
  final mine = status['mine'] == true;
  if (mine && s.telegram.deviceVersion == status['version']) return true;
  if (status['assigned'] == true &&
          !mine &&
          !await confirmDialog(
            context,
            title: tgText('指定本机执行', 'Use this device'),
            message: tgText(
              '同一账号仅一台设备可执行。切换后旧设备停止，本机需逐个聊天开启。离线及系统挂起期间不补发。',
              'Switching stops the other device. Enable each chat here. Missed messages are skipped.',
            ),
            confirmText: tgText('使用本机', 'Use this device'),
          ) ||
      !current())
    return false;
  final next = mine
      ? status
      : await ExecutionDevice.request(
          'take',
          version: status['version'] as int,
        );
  if (!current() || next['mine'] != true) return false;
  await s.telegram.setDevice(next['version'] as int);
  return current();
}

Future<bool> prepareOwnWriting(
  BuildContext context,
  SummaryController s,
  bool Function() valid,
) async {
  final generation = s.generation;
  bool active() => context.mounted && generation == s.generation && valid();
  if (s.isConfigured) return true;
  if (s.integrated && !s.aiRequestsPaused) {
    try {
      final available = await TelegramRuntime.load(s);
      if (!active()) return false;
      final model = s.telegram.defaultModel;
      if (model != null && available.any(model.matches)) {
        s.enabled = true;
        return s.isConfigured;
      }
    } catch (_) {
      if (!active()) return false;
    }
  }
  if (!active()) return false;
  await NavoRouter.pushPage<void>(context, const TelegramSettingsPage());
  return active() && s.isConfigured;
}

class TelegramSettingsPage extends StatefulWidget {
  const TelegramSettingsPage({super.key});
  @override
  State<TelegramSettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<TelegramSettingsPage> {
  List<TaskModel>? choices;
  bool running = false;
  late final int account = context
      .read<SummaryController>()
      .accountScope
      .revision;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) load();
    });
  }

  bool get current =>
      mounted &&
      account == context.read<SummaryController>().accountScope.revision;
  Future<void> load() async {
    final owner = context.read<SummaryController>();
    try {
      final list = await TelegramRuntime.load(owner);
      if (current) setState(() => choices = list);
    } catch (_) {
      if (current) setState(() => choices = []);
    }
  }

  Future<void> open(Widget page) async {
    await NavoRouter.pushPage<void>(context, page);
    if (current) await load();
  }

  Future<void> pick([TelegramTask? task]) async {
    final owner = context.read<SummaryController>();
    final options = choices;
    if (options == null) return;
    if (options.isEmpty) {
      await open(const AiAssistantView());
      return;
    }
    final selected = task == null
        ? owner.telegram.defaultModel
        : owner.telegram.overrideFor(task);
    final index = await showGlassSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => ListView(
        shrinkWrap: true,
        children: [
          if (task != null)
            ListTile(
              title: Text(tgText('使用 Telegram 默认模型', 'Use Telegram default')),
              selected: selected == null,
              onTap: () => Navigator.pop(c, -1),
            ),
          for (final (i, m) in options.indexed)
            ListTile(
              title: Text(m.id),
              subtitle: Text(m.label),
              trailing: selected?.matches(m) == true
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(c, i),
            ),
        ],
      ),
    );
    if (index != null && current)
      await owner.telegram.select(
        index < 0 ? null : options[index],
        task: task,
      );
  }

  Future<void> takeDevice() async {
    if (running) return;
    final owner = context.read<SummaryController>();
    setState(() => running = true);
    try {
      final status = await replyDeviceStatus(context, () => current);
      if (!current || status == null) return;
      if (status['mine'] == true &&
          owner.telegram.deviceVersion == status['version']) {
        if (!await confirmDialog(
              context,
              title: tgText('本机正在执行', 'This device is active'),
              message: tgText(
                '停止本机自动发送和固定回复，保留回复建议。',
                'Stop automatic sending and fixed replies. Keep local suggestions.',
              ),
              confirmText: tgText('停止执行', 'Stop replies'),
            ) ||
            !current)
          return;
        await ExecutionDevice.request(
          'release',
          version: status['version'] as int,
        );
        if (current) await owner.telegram.setDevice(null);
        if (current)
          showToast(context, tgText('已停止自动回复', 'Automatic replies stopped'));
      } else {
        if (await activateDevice(context, owner, status, () => current) &&
            current)
          showToast(
            context,
            tgText(
              '已指定本机，请在聊天详情中开启回复',
              'Device selected. Enable replies in chat details.',
            ),
          );
      }
    } catch (e) {
      if (current) showToast(context, deviceError(e));
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SummaryController>();
    final t = s.telegram;
    if (!current) return const SizedBox.shrink();
    Widget row(
      IconData icon,
      String title,
      String? detail,
      VoidCallback? tap,
    ) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: detail == null
          ? null
          : Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: tap,
    );
    final model = t.defaultModel;
    return Scaffold(
      appBar: const NavoGlassAppBar(title: Text('Telegram · AI')),
      body: SafeArea(
        child: NavoPageContent(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SettingsCard.rows(
                children: [
                  row(
                    Icons.hub_outlined,
                    tgText('默认模型', 'Default model'),
                    choices == null
                        ? tgText('载入中…', 'Loading…')
                        : displayModel(model),
                    choices == null ? null : () => pick(),
                  ),
                  if (choices != null &&
                      model != null &&
                      !choices!.any(model.matches))
                    ListTile(
                      subtitle: Text(
                        tgText(
                          '模型不可用，请重新选择',
                          'Model unavailable. Please choose another.',
                        ),
                      ),
                    ),
                  SwitchListTile.adaptive(
                    title: Text(tgText('聊天内 AI', 'AI in chats')),
                    subtitle: Text(
                      tgText(
                        '用个人模型处理选中的消息，使用你的额度。自动回复需在聊天详情中开启。',
                        'Process messages using your model and quota. Set up automatic replies in chat details.',
                      ),
                    ),
                    value: s.manualEnabled,
                    onChanged: (v) async {
                      if (v && model == null) {
                        await pick();
                        if (!current || t.defaultModel == null) return;
                      }
                      if (!v)
                        await t.write({
                          'auto': false,
                          'replyRevisions': <String, String>{},
                          'rules': {
                            for (final e
                                in (t.values['rules'] as Map? ?? {}).entries)
                              if (e.value == 'fixed') e.key: e.value,
                          },
                          'knowledge': <String, dynamic>{},
                        });
                      if (current) s.enabled = v;
                    },
                  ),
                  row(
                    Icons.manage_accounts_outlined,
                    tgText('账号与模型', 'Accounts and models'),
                    null,
                    () => open(const AiAssistantView()),
                  ),
                  if (s.hasConfiguration || s.hasLegacyKey)
                    row(
                      Icons.key_outlined,
                      tgText('原有个人配置', 'Existing personal configuration'),
                      s.hasLegacyKey
                          ? s.legacyHost
                          : Uri.tryParse(s.baseUrl)?.host,
                      () => open(const SummarySettingsView(legacy: true)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              SettingsCard.rows(
                children: [
                  row(
                    Icons.forum_outlined,
                    tgText('Telegram 记录', 'Telegram records'),
                    tgText('总结、简报和聊天记忆', 'Summaries, briefings and notes'),
                    () => open(const TelegramRecordsPage()),
                  ),
                  row(
                    Icons.devices_outlined,
                    tgText('自动回复执行设备', 'Reply device'),
                    running
                        ? tgText('核对中…', 'Checking…')
                        : t.deviceVersion != null
                        ? tgText('核对或停止本机执行', 'Check or release this device')
                        : tgText(
                            '默认手动 · 指定本机',
                            'Manual by default · Use this device',
                          ),
                    !running ? takeDevice : null,
                  ),
                  row(
                    Icons.auto_awesome_outlined,
                    tgText('智能回复与知识库', 'Smart reply and knowledge'),
                    tgText('在聊天详情中设置', 'Enable separately in each chat'),
                    () => open(const SmartReplySettingsView()),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SettingsCard.rows(
                children: [
                  SwitchListTile.adaptive(
                    title: Text(AppStrings.t('aiClientPause')),
                    subtitle: Text(
                      tgText(
                        '暂停期间，固定回复也会停止。',
                        'Pausing also stops fixed replies.',
                      ),
                    ),
                    value: s.aiRequestsPaused,
                    onChanged: (v) => s.aiRequestsPaused = v,
                  ),
                  ExpansionTile(
                    title: Text(
                      tgText('高级 · 按功能选择模型', 'Advanced · Task models'),
                    ),
                    children: [
                      for (final task in TelegramTask.values)
                        row(
                          Icons.tune,
                          taskName(task),
                          t.overrideFor(task) == null
                              ? tgText('跟随默认模型', 'Use default')
                              : displayModel(t.overrideFor(task)),
                          () => pick(task),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
