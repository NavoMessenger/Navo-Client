//
//  memory_card.dart
//
//  Editable session memory strip under chat header / above pinned.
//

import 'package:flutter/material.dart';
import '../../chat_tools/tools_ui.dart' as ct;
import 'package:navo/components/app_icons.dart';
import '../../auth/local_account_scope.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../components/confirm_dialog.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../../read_later/read_later_store.dart';
import '../../theme/app_theme.dart';
import '../semantic/semantic_search.dart';
import 'memory_store.dart';
import '../../tdlib/td_client.dart';
import 'package:navo/components/navo_glass_components.dart';

class ChatMemoryCard extends StatelessWidget {
  const ChatMemoryCard({
    super.key,
    required this.chatId,
    required this.chatTitle,
    this.onAddToReadLater,
    this.topic,
  });

  final int chatId;
  final int? topic;
  final String chatTitle;
  final VoidCallback? onAddToReadLater;

  Future<void> _edit(BuildContext context) async {
    final store = context.read<ChatMemoryStore>();
    final scopeRevision = LocalAccountScope.shared.revision;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    final existing = store.noteFor(chatId)?.text ?? '';
    final controller = TextEditingController(text: existing);
    final result = await showGlassDialog<String>(
      context: context,
      title: AppStringKeys.memoryEditTitle,
      content: TextField(
        controller: controller,
        maxLines: 4,
        autofocus: true,
        decoration: InputDecoration(
          hintText: AppStrings.t(AppStringKeys.memoryHint),
          hintStyle: AppTextStyle.footnote(context.colors.textTertiary),
        ),
      ),
      actions: (ctx) => [
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.countryPickerCancel),
          onTap: () => Navigator.of(ctx).pop(),
        ),
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.confirmOk),
          emphasized: true,
          onTap: () => Navigator.of(ctx).pop(controller.text),
        ),
      ],
    );
    controller.dispose();
    if (result == null ||
        !context.mounted ||
        scopeRevision != LocalAccountScope.shared.revision ||
        !TdClient.shared.isClientActiveForSlot(slot, client))
      return;
    await store.setNote(chatId, result);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ct.tools,
      builder: (ctx, _) => _content(ctx),
    );
  }

  Widget _content(BuildContext context) {
    final pinned = !ct.ToolFlags.memory
        ? null
        : ct.tools.notes.values
              .where(
                (n) =>
                    n['chat'] == chatId &&
                    (n['topic'] ?? 0) == (topic ?? 0) &&
                    n['pinned'] == true &&
                    n['done'] != true &&
                    n['archived'] != true &&
                    n['lost'] != true,
              )
              .firstOrNull;
    final store = context.watch<ChatMemoryStore>();
    final note = store.noteFor(chatId);
    final c = context.colors;
    final brand = context.colors.action;
    final String text = pinned?['note'] ?? note?.text.trim() ?? '';

    if (text.isEmpty) {
      return const SizedBox.shrink();
    }

    return glassCard(
      enableBlur: false,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () =>
              pinned == null ? _edit(context) : ct.editNote(context, pinned),
          onLongPress: () async {
            if (pinned != null) {
              pinned.remove('pinned');
              ct.tools.save();
              return;
            }
            await store.clear(chatId);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: NavoActionRow(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.bookmark_outline, size: 16, color: brand),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(AppStringKeys.memoryCardTitle),
                        style: AppTextStyle.tiny(
                          brand,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote(
                          c.textPrimary,
                        ).copyWith(height: 1.3),
                      ),
                    ],
                  ),
                ),
                if (pinned == null)
                  NavoGlassIconButton(
                    tooltip: AppStrings.t(AppStringKeys.memoryIndexChat),
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    onPressed: () async {
                      final semantic = context.read<SemanticSearchController>();
                      final on = !semantic.isIndexed(chatId);
                      await semantic.setIndexed(chatId, on);
                    },
                    icon: Icon(
                      context.watch<SemanticSearchController>().isIndexed(
                            chatId,
                          )
                          ? Icons.travel_explore
                          : Icons.travel_explore_outlined,
                      color: c.textSecondary,
                    ),
                  ),
                if (pinned == null)
                  NavoGlassIconButton(
                    tooltip: AppStrings.t(AppStringKeys.readLaterAction),
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    onPressed: () async {
                      await ReadLaterStore.shared.add(
                        ReadLaterItem(
                          chatId: chatId,
                          messageId: DateTime.now().millisecondsSinceEpoch,
                          chatTitle: chatTitle,
                          preview: text,
                          date: DateTime.now().millisecondsSinceEpoch ~/ 1000,
                          addedAt: DateTime.now().millisecondsSinceEpoch,
                        ),
                      );
                      onAddToReadLater?.call();
                    },
                    icon: Icon(NavoGlyph.clock, color: c.textSecondary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Public helper to open the edit dialog from menus.
Future<void> editChatMemory(BuildContext context, {required int chatId}) async {
  final store = context.read<ChatMemoryStore>();
  final scopeRevision = LocalAccountScope.shared.revision;
  final slot = TdClient.shared.activeSlot;
  final client = TdClient.shared.requestClientId;
  final existing = store.noteFor(chatId)?.text ?? '';
  final controller = TextEditingController(text: existing);
  final result = await showGlassDialog<String>(
    context: context,
    title: AppStringKeys.memoryEditTitle,
    content: TextField(
      controller: controller,
      maxLines: 4,
      autofocus: true,
      decoration: InputDecoration(
        hintText: AppStrings.t(AppStringKeys.memoryHint),
      ),
    ),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(ctx).pop(),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.confirmOk),
        emphasized: true,
        onTap: () => Navigator.of(ctx).pop(controller.text),
      ),
    ],
  );
  controller.dispose();
  if (result == null ||
      !context.mounted ||
      scopeRevision != LocalAccountScope.shared.revision ||
      !TdClient.shared.isClientActiveForSlot(slot, client))
    return;
  await store.setNote(chatId, result);
}
