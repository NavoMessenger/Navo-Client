import 'package:flutter/material.dart';
import '../../components/confirm_dialog.dart';
import '../../components/navo_glass_components.dart';
import '../../settings/keyword_blocker.dart';
import '../../summary/summary_controller.dart';
import '../ai_gateway.dart';
import '../ai_safety.dart';
import 'settings.dart';
import 'preferences.dart';

/// Deliberately accepts no chat, peer, message or history.
Future<String?> editOwnReply(
  BuildContext context,
  SummaryController owner, {
  String? fixed,
  String? reason,
}) => showGlassSheet<String>(
  context: context,
  scrollMode: OverlayScrollMode.shell,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _ReplyEditor(owner, fixed, reason),
);

class _ReplyEditor extends StatefulWidget {
  const _ReplyEditor(this.owner, this.fixed, this.reason);
  final String? reason;
  final SummaryController owner;
  final String? fixed;
  @override
  State<_ReplyEditor> createState() => _ReplyEditorState();
}

class _ReplyEditorState extends State<_ReplyEditor> {
  late final input = TextEditingController(text: widget.fixed ?? '');
  late final int generation, revision;
  bool working = false, preview = false;
  String? error;
  bool get fixed => widget.fixed != null;
  bool get current =>
      mounted &&
      generation == widget.owner.generation &&
      revision == widget.owner.telegram.revision;
  @override
  void initState() {
    super.initState();
    generation = widget.owner.generation;
    revision = widget.owner.telegram.revision;
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final value = input.text.trim();
    if (working || value.isEmpty) return;
    if (!current) {
      Navigator.pop(context);
      return;
    }
    if (AiSafety.isSensitive(value) || KeywordBlocker.shared.matches(value)) {
      setState(
        () => error = tgText(
          '请移除敏感或已屏蔽的内容。',
          'Remove sensitive or blocked text.',
        ),
      );
      return;
    }
    if (fixed || preview) {
      Navigator.pop(context, value);
      return;
    }
    setState(() {
      working = true;
      error = null;
    });
    try {
      final output = (await AiGateway.complete(
        controller: widget.owner,
        task: TelegramTask.draft,
        system:
            'Write one concise natural reply from the author’s own instructions. Use the author’s language unless specified. Output only the reply, without quotes. Do not invent details.',
        user: value,
        maxTokens: 512,
      )).trim();
      if (!current) return;
      if (output.isEmpty ||
          output.length > 2000 ||
          AiSafety.isSensitive(output) ||
          KeywordBlocker.shared.matches(output))
        throw StateError('invalid_reply');
      input.text = output;
      setState(() => preview = true);
    } catch (e) {
      if (current)
        setState(
          () => error = e is AiGatewayException && e.kind == AiErrorKind.quota
              ? tgText(
                  '请检查模型服务商的可用额度。',
                  'Check your model provider’s available quota.',
                )
              : tgText(
                  '拟稿失败，请检查个人模型、登录状态和网络后重试。',
                  'Check your model, sign-in and network, then retry.',
                ),
        );
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = displayModel(widget.owner.telegram.model(TelegramTask.draft));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            fixed
                ? tgText('固定回复', 'Fixed reply')
                : preview
                ? tgText('检查并编辑', 'Review and edit')
                : tgText('按我的描述拟稿', 'Draft from my instructions'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (!fixed && !preview && widget.reason != null) ...[
            const SizedBox(height: 8),
            Text(widget.reason!, style: Theme.of(context).textTheme.bodyMedium),
          ],
          const SizedBox(height: 8),
          Text(
            fixed
                ? tgText(
                    '仅在本机运行，不调用模型。下一步确认发送范围。',
                    'Runs on this device without a model. Confirm delivery next.',
                  )
                : preview
                ? tgText(
                    '放入输入框后，由你决定是否发送。',
                    'You decide when to send from the composer.',
                  )
                : tgText(
                    '只发送下方自己写的要求给 $model，使用个人额度。不会附带原消息或聊天记录。',
                    'Only your instructions go to $model using your quota. No chat messages are included.',
                  ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: input,
            autofocus: true,
            readOnly: working,
            minLines: 2,
            maxLines: 5,
            maxLength: fixed ? 500 : 2000,
            onChanged: (_) => setState(() => error = null),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              errorText: error,
              errorMaxLines: 3,
              hintText: fixed
                  ? tgText('我现在不方便，稍后回复你。', 'I’m away and will reply later.')
                  : tgText(
                      '例如，礼貌地婉拒邀请，感谢对方。',
                      'Politely decline an invitation and say thanks.',
                    ),
            ),
          ),
          NavoGlassButton(
            prominent: true,
            onPressed: working || input.text.trim().isEmpty ? null : submit,
            child: Text(
              working
                  ? tgText('拟稿中…', 'Drafting…')
                  : fixed
                  ? tgText('下一步', 'Next')
                  : preview
                  ? tgText('放入输入框', 'Insert draft')
                  : tgText('生成草稿', 'Draft reply'),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
        ],
      ),
    );
  }
}
