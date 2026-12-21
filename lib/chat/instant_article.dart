import 'dart:io';

import 'package:flutter/material.dart';

import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import 'telegram_rich_text.dart';

List<RichMessageBlock> articleBlocks(TdObject page) =>
    TDParse.richMessageBlocks({
      '@type': 'messageRichMessage',
      'message': {'@type': 'richMessage', 'blocks': page['blocks']},
    });

class InstantArticle extends StatelessWidget {
  const InstantArticle({
    super.key,
    required this.blocks,
    required this.url,
    required this.rtl,
    required this.slot,
    required this.clientId,
    required this.openOriginal,
  });
  final List<RichMessageBlock> blocks;
  final Uri url;
  final bool rtl;
  final int slot, clientId;
  final VoidCallback openOriginal;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: NavoGlassAppBar(
      title: Text(url.host),
      actions: [
        IconButton(
          icon: const Icon(Icons.open_in_new),
          onPressed: openOriginal,
          tooltip: AppStrings.t(AppStringKeys.miniAppExternal),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: ListView.separated(
              padding: const EdgeInsets.all(24),
              itemCount: blocks.length,
              separatorBuilder: (_, _) => const SizedBox(height: 16),
              itemBuilder: (ctx, i) {
                final block = blocks[i];
                if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) {
                  return const SizedBox.shrink();
                }
                final file = block.photo?.image;
                if (file != null) {
                  return FutureBuilder<String?>(
                    future: TdFileCenter.shared.path(
                      file.id,
                      accountSlot: slot,
                    ),
                    builder: (_, s) =>
                        s.data != null &&
                            TdClient.shared.isClientActiveForSlot(
                              slot,
                              clientId,
                            )
                        ? Image.file(
                            File(s.data!),
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.broken_image_outlined),
                          )
                        : const SizedBox(
                            height: 80,
                            child: Center(child: Icon(Icons.image_outlined)),
                          ),
                  );
                }
                if (block.tableRows.isNotEmpty) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final row in block.tableRows)
                          SelectableText(
                            row.map((v) => v.text).join('   ·   '),
                          ),
                      ],
                    ),
                  );
                }
                return TelegramRichText(
                  text: block.mathExpression ?? block.text,
                  entities: block.entities,
                  selectable: true,
                  style: i == 0
                      ? Theme.of(ctx).textTheme.headlineSmall
                      : Theme.of(
                          ctx,
                        ).textTheme.bodyLarge?.copyWith(height: 1.55),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}
