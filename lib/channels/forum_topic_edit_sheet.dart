//
//  forum_topic_edit_sheet.dart
//
//  Create / edit forum topic: name field, preset emoji grid (resolved to a
//  custom emoji id via getStickers) and the 8-color topic palette. Color is
//  only settable on create (TDLib editForumTopic has no color parameter).
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'forum_topic_controller.dart';

const forumTopicColors = <int>[
  0xFF6FB9F0,
  0xFFFFD67E,
  0xFFCB86DB,
  0xFF8EEE98,
  0xFFFF93B2,
  0xFFFB6F5F,
  0xFFFDC674,
  0xFF5F8DFB,
];

const _presetEmojis = <String>[
  '🎮',
  '📢',
  '🎵',
  '📷',
  '✈️',
  '⚽',
  '📚',
  '🎬',
  '💬',
  '🍕',
  '🐱',
  '🌙',
  '🔥',
  '🎯',
  '💡',
  '🧩',
  '☕',
  '🎁',
  '🚀',
  '🌈',
  '❤️',
  '💼',
  '🛠️',
  '🌿',
];

/// Returns true when the topic was created or saved successfully.
Future<bool> showForumTopicEditSheet(
  BuildContext context, {
  required int chatId,
  ForumTopicItem? topic,
  ValueChanged<int>? onCreated,
}) async {
  final controller = ForumTopicController.shared;
  var result = false;
  await showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (sheetContext) {
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: _ForumTopicEditBody(
          chatId: chatId,
          topic: topic,
          onCreated: onCreated,
          onSaved: () => result = true,
          onAction: (saved) async {
            if (saved) result = true;
            Navigator.of(sheetContext).pop();
          },
        ),
      );
    },
  );
  if (result) {
    // 返回后由调用方刷新列表/线程头。
    unawaited(controller.load(chatId, refresh: true));
  }
  return result;
}

class _ForumTopicEditBody extends StatefulWidget {
  const _ForumTopicEditBody({
    required this.chatId,
    required this.topic,
    required this.onSaved,
    this.onCreated,
    required this.onAction,
  });

  final int chatId;
  final ForumTopicItem? topic;
  final VoidCallback onSaved;
  final ValueChanged<int>? onCreated;
  final Future<void> Function(bool saved) onAction;

  @override
  State<_ForumTopicEditBody> createState() => _ForumTopicEditBodyState();
}

class _ForumTopicEditBodyState extends State<_ForumTopicEditBody> {
  late final TextEditingController _name = TextEditingController(
    text: widget.topic?.name ?? '',
  );
  late int _color = widget.topic?.iconColor ?? forumTopicColors.first;
  String? _emoji;
  bool _saving = false;

  static final Map<String, int> _emojiIdCache = {};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<int> _resolveEmojiId(String emoji) async {
    final cached = _emojiIdCache[emoji];
    if (cached != null) return cached;
    try {
      final result = await TdClient.shared.query({
        '@type': 'getStickers',
        'sticker_type': {'@type': 'stickerTypeCustomEmoji'},
        'query': emoji,
        'limit': 1,
      });
      final stickers = result.objects('stickers') ?? const [];
      if (stickers.isNotEmpty) {
        final id =
            stickers.first.obj('full_type')?.int64('custom_emoji_id') ?? 0;
        if (id != 0) {
          _emojiIdCache[emoji] = id;
          return id;
        }
      }
    } catch (_) {}
    _emojiIdCache[emoji] = 0;
    return 0;
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);
    final emojiId = _emoji == null
        ? (widget.topic?.iconCustomEmojiId ?? 0)
        : await _resolveEmojiId(_emoji!);
    final saved = widget.topic == null
        ? await ForumTopicController.shared.createTopic(
            widget.chatId,
            name,
            iconColor: _color,
            onCreated: widget.onCreated,
            iconCustomEmojiId: emojiId,
          )
        : await ForumTopicController.shared.editTopic(
            widget.chatId,
            widget.topic!.id,
            name,
            iconCustomEmojiId: emojiId,
          );
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) widget.onSaved();
    await widget.onAction(saved);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isEdit = widget.topic != null;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppStrings.t(
                isEdit
                    ? AppStringKeys.forumTopicEditTitle
                    : AppStringKeys.forumTopicCreateTitle,
              ),
              textAlign: TextAlign.center,
              style: AppTextStyle.title(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _TopicPreview(emoji: _emoji, color: _color),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _name,
                    maxLength: 128,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: AppStrings.t(AppStringKeys.topicChatTopicTitle),
                      counterText: '',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              AppStrings.t(AppStringKeys.forumTopicIconLabel),
              style: AppTextStyle.footnote(c.textTertiary),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final emoji in _presetEmojis)
                  GestureDetector(
                    onTap: () =>
                        setState(() => _emoji = _emoji == emoji ? null : emoji),
                    child: Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _emoji == emoji
                            ? context.colors.action.withValues(alpha: 0.22)
                            : c.groupedBackground,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _emoji == emoji
                              ? context.colors.action
                              : c.divider,
                          width: _emoji == emoji ? 1.6 : 1,
                        ),
                      ),
                      child: Text(
                        emoji,
                        style: const TextStyle(
                          fontSize: AppTextSize.sectionTitle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (!isEdit) ...[
              const SizedBox(height: 16),
              Text(
                AppStrings.t(AppStringKeys.forumTopicIconLabel),
                style: AppTextStyle.footnote(c.textTertiary),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                children: [
                  for (final color in forumTopicColors)
                    GestureDetector(
                      onTap: () => setState(() => _color = color),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Color(color),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _color == color
                                ? c.textPrimary
                                : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                        child: _color == color
                            ? const Icon(
                                NavoGlyph.check,
                                size: 18,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: NavoGlassButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: Text(
                      AppStrings.t(AppStringKeys.countryPickerCancel),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: NavoGlassButton(
                    prominent: true,
                    onPressed: _saving ? null : _submit,
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            AppStrings.t(
                              isEdit
                                  ? AppStringKeys.forumTopicSave
                                  : AppStringKeys.forumTopicCreate,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TopicPreview extends StatelessWidget {
  const _TopicPreview({required this.emoji, required this.color});

  final String? emoji;
  final int color;

  @override
  Widget build(BuildContext context) {
    final bg = Color(color).withValues(
      alpha: Theme.of(context).brightness == Brightness.dark ? 0.32 : 0.18,
    );
    return Container(
      width: 52,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(
        emoji ?? '💬',
        style: const TextStyle(fontSize: AppTextSize.pageTitle),
      ),
    );
  }
}
