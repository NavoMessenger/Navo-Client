import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../miniapp/telegram_invoice_checkout.dart';
import '../chat/document_file_row.dart';
import '../chat/link_handler.dart';
import '../chat/telegram_link_parser.dart';
import '../chat/login_url_handler.dart';
import '../chat/message_text_content.dart';
import '../chat/message_presentation.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../miniapp/mini_app_launcher.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

class TopicPostContent extends StatelessWidget {
  const TopicPostContent({
    required this.clientId,
    super.key,
    required this.chatId,
    required this.message,
    required this.text,
    required this.textStyle,
    this.maxTextLines,
    this.textOverflow = TextOverflow.clip,
    this.imageReactions,
  });

  final int clientId;
  final int chatId;
  final ChatMessage message;
  final String text;
  final TextStyle textStyle;
  final int? maxTextLines;
  final TextOverflow textOverflow;
  final Widget? imageReactions;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    final documentCaption = message.document == null ? '' : text.trim();
    if (text.isNotEmpty && message.document == null) {
      children.add(
        MessageTextContent(
          text: text,
          entities: message.textEntities,
          maxLines: maxTextLines,
          overflow: textOverflow,
          color: textStyle.color ?? context.colors.textPrimary,
          linkColor: context.colors.linkBlue,
          chatId: chatId,
        ),
      );
    }
    if (message.image != null) {
      children.add(_TopicContentImage(message: message));
      final reactions = imageReactions;
      if (reactions != null) children.add(reactions);
    }
    if (message.document != null) {
      children.add(
        _TopicFileCard(
          chatId: chatId,
          messageId: message.id,
          document: message.document!,
          caption: documentCaption,
          captionEntities: message.textEntities,
        ),
      );
    }
    if (message.buttonRows.isNotEmpty) {
      children.add(
        _TopicButtonRows(clientId: clientId, chatId: chatId, message: message),
      );
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return MessageTypographyScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _TopicContentImage extends StatelessWidget {
  const _TopicContentImage({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width - 28;
    final height = _imageHeight(width);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.small),
      child: SizedBox(
        width: width,
        height: height,
        child: TDImage(
          photo: message.image,
          cornerRadius: 6,
          cacheWidth: (width * MediaQuery.of(context).devicePixelRatio).round(),
          cacheHeight: (height * MediaQuery.of(context).devicePixelRatio)
              .round(),
        ),
      ),
    );
  }

  double _imageHeight(double width) {
    final w = message.imageWidth;
    final h = message.imageHeight;
    if (w == null || h == null || w <= 0 || h <= 0) return width * 0.62;
    final ratio = (h / w).clamp(0.45, 1.25);
    return width * ratio;
  }
}

class _TopicFileCard extends StatelessWidget {
  const _TopicFileCard({
    required this.chatId,
    required this.messageId,
    required this.document,
    required this.caption,
    required this.captionEntities,
  });

  final int chatId;
  final int messageId;
  final MessageDocument document;
  final String caption;
  final List<MessageTextEntity> captionEntities;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return glassSurface(
      semantic: GlassSemantic.card,
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.small),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DocumentFileRow(
            doc: document,
            chatId: chatId,
            messageId: messageId,
            compact: true,
          ),
          if (caption.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(height: 0.5, color: c.divider),
            const SizedBox(height: 8),
            MessageTextContent(
              text: caption,
              entities: captionEntities,
              color: c.textPrimary,
              linkColor: c.linkBlue,
              chatId: chatId,
            ),
          ],
        ],
      ),
    );
  }
}

class _TopicButtonRows extends StatelessWidget {
  const _TopicButtonRows({
    required this.clientId,
    required this.chatId,
    required this.message,
  });

  final int clientId;
  final int chatId;
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = message.buttonRows
        .where((row) => row.isNotEmpty)
        .toList(growable: false);
    if (rows.isEmpty) return const SizedBox.shrink();
    // Cap to feed width; stretch so multi-button rows share space evenly.
    // Prefer parent max width over IntrinsicWidth so long labels can wrap.
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.92,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var r = 0; r < rows.length; r++) ...[
              if (r > 0) const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < rows[r].length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _pressButton(context, rows[r][i]),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 38),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: c.searchFill,
                            borderRadius: BorderRadius.circular(
                              AppRadius.small,
                            ),
                            border: Border.all(color: c.divider, width: 0.5),
                          ),
                          child: Text(
                            rows[r][i].text,
                            maxLines: 3,
                            softWrap: true,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: AppTextStyle.body(
                              c.linkBlue,
                              weight: AppTextWeight.medium,
                            ).copyWith(height: 1.25),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _pressButton(BuildContext context, MessageButton button) async {
    if (button.isWebApp) {
      final url = button.url;
      if (url != null && TelegramLinkParser.isTelegramLink(url)) {
        await openLink(context, url);
        return;
      }
      final botUserId = message.senderId;
      if (url == null || url.isEmpty || botUserId == null || botUserId <= 0) {
        if (context.mounted) {
          showToast(context, AppStringKeys.miniAppOpenFailed);
        }
        return;
      }
      await openMiniAppFromButton(
        context,
        chatId: chatId,
        botUserId: botUserId,
        url: url,
        title: button.text,
      );
      return;
    }
    final url = button.url;
    if (button.type == 'inlineKeyboardButtonTypeLoginUrl') {
      if (url == null || url.isEmpty) {
        showToast(context, AppStringKeys.chatButtonUnsupported);
        return;
      }
      await openLoginUrlButton(
        context,
        chatId: chatId,
        messageId: message.id,
        buttonId: button.loginUrlId,
        fallbackUrl: url,
        buttonText: button.text,
      );
      return;
    }
    if (url != null && url.isNotEmpty) {
      await openLink(context, url);
      return;
    }
    final userId = button.userId;
    if (userId != null && userId > 0) {
      await openLink(context, 'tg://user?id=$userId');
      return;
    }
    final copyText = button.copyText;
    if (copyText != null && copyText.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: copyText));
      if (context.mounted) {
        showToast(context, AppStrings.t(AppStringKeys.topicPostContentCopied));
      }
      return;
    }
    if (button.isBuy) {
      await openMessageInvoice(context, chatId, message.id, clientId: clientId);
      return;
    }
    if (button.isCallback) {
      try {
        final answer = await TdClient.shared.query({
          '@type': 'getCallbackQueryAnswer',
          'chat_id': chatId,
          'message_id': message.id,
          'payload': {
            '@type': 'callbackQueryPayloadData',
            'data': button.data ?? '',
          },
        });
        if (!context.mounted) return;
        final answerUrl = answer.str('url');
        if (answerUrl != null && answerUrl.isNotEmpty) {
          await openLink(context, answerUrl);
          return;
        }
        final text = answer.str('text');
        if (text != null && text.isNotEmpty) showToast(context, text);
      } catch (_) {
        if (context.mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.topicPostContentActionFailed),
          );
        }
      }
      return;
    }
    final query = button.switchInlineQuery;
    if (query != null && query.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: query));
      if (context.mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.topicPostContentCopiedQuery),
        );
      }
      return;
    }
  }
}
