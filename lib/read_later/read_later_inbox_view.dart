//
//  read_later_inbox_view.dart
//
//  Local read-later inbox list.
//

import '../chat_tools/tools_ui.dart' as ct;
import 'package:flutter/material.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import '../auth/local_account_scope.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../app/chat_open_request.dart';
import '../app/navo_router.dart';
import '../components/confirm_dialog.dart';
import '../components/modern_ui.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../theme/glass_surface_style.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'read_later_store.dart';

class ReadLaterInboxView extends StatelessWidget {
  const ReadLaterInboxView({
    super.key,
    this.showBackButton = true,
    this.onBack,
    this.onOpenDetail,
  });

  final bool showBackButton;

  /// When set (e.g. bottom-tab tools chrome), used instead of [Navigator.maybePop].
  final VoidCallback? onBack;
  final ValueChanged<Widget>? onOpenDetail;

  Future<void> _openItem(BuildContext context, ReadLaterItem item) async {
    final scopeRevision = LocalAccountScope.shared.revision;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.requestClientId;
    bool current() =>
        context.mounted &&
        scopeRevision == LocalAccountScope.shared.revision &&
        TdClient.shared.isClientActiveForSlot(slot, client);
    final store = ReadLaterStore.shared;
    await store.markRead(chatId: item.chatId, messageId: item.messageId);

    // Soft-check that the message still exists.
    try {
      await TdClient.shared
          .queryTo({
            '@type': 'getMessage',
            'chat_id': item.chatId,
            'message_id': item.messageId,
          }, client)
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      if (!current()) return;
      final remove = await confirmDialog(
        context,
        title: AppStringKeys.readLaterUnavailableTitle,
        message: AppStringKeys.readLaterUnavailableBody,
        confirmText: AppStringKeys.readLaterRemove,
        destructive: true,
      );
      if (remove && current()) {
        await store.remove(chatId: item.chatId, messageId: item.messageId);
      }
      return;
    }

    if (!current()) return;
    ChatMessage? seed;
    try {
      final chat = await TdClient.shared.queryTo({
        '@type': 'getChat',
        'chat_id': item.chatId,
      }, client);
      seed = TDParse.chat(chat)?.lastChatMessage;
    } catch (_) {}
    if (!current()) return;
    NavoRouter.openChatRequest(
      context,
      ChatOpenRequest(
        chatId: item.chatId,
        title: item.chatTitle,
        targetMessageId: item.messageId,
        seedMessage: seed,
        source: ChatOpenSource.readLater,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final store = context.watch<ReadLaterStore>();
    final items = store.items;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: NavoFixedChrome(
          header: NavHeader(
            title: AppStrings.t(AppStringKeys.readLaterTitle),
            rootTitle: !showBackButton,
            automaticallyImplyBack: showBackButton,
            onBack: showBackButton
                ? (onBack ?? () => Navigator.of(context).maybePop())
                : null,
          ),
          body: ct.ToolsInbox(
            inbox: items.isEmpty
                ? const EmptyState(
                    title: AppStringKeys.readLaterEmpty,
                    icon: HeroAppIcons.clock,
                  )
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      12,
                      12,
                      24 + MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return Dismissible(
                        key: ValueKey(item.key),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          decoration: BoxDecoration(
                            color: AppTheme.dangerFill,
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                          ),
                          child: const Icon(
                            NavoGlyph.trash,
                            color: Colors.white,
                          ),
                        ),
                        onDismissed: (_) {
                          store.remove(
                            chatId: item.chatId,
                            messageId: item.messageId,
                          );
                          showToast(context, AppStringKeys.readLaterRemoved);
                        },
                        child: Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(
                            AppRadius.control,
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                            onTap: () => _openItem(context, item),
                            child: glassPanel(
                              context,
                              semantic: GlassSemantic.card,
                              borderRadius: BorderRadius.circular(
                                AppRadius.control,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  12,
                                  14,
                                  12,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        if (!item.read)
                                          Container(
                                            width: 8,
                                            height: 8,
                                            margin: const EdgeInsets.only(
                                              right: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: context.colors.action,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        Expanded(
                                          child: Text(
                                            item.chatTitle.isEmpty
                                                ? AppStrings.t(
                                                    AppStringKeys
                                                        .readLaterUnknownChat,
                                                  )
                                                : item.chatTitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTextStyle.body(
                                              c.textPrimary,
                                              weight: AppTextWeight.semibold,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          DateText.listLabel(item.date),
                                          style: AppTextStyle.caption(
                                            c.textTertiary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      item.preview.isEmpty
                                          ? AppStrings.t(
                                              AppStringKeys.readLaterNoPreview,
                                            )
                                          : item.preview,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.callout(
                                        c.textSecondary,
                                      ).copyWith(height: 1.3),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}
