import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../chat/custom_emoji.dart' show parseStickers;
import '../chat/emoji_catalog.dart';
import '../chat/emoji_store.dart';
import '../chat/sticker_item.dart';
import '../chat/sticker_preview.dart';
import '../chat/sticker_store.dart';
import '../components/confirm_dialog.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import 'badge_account.dart';
import 'badge_media_import.dart';
import 'community_badge_reference.dart';

Future<CommunityBadgeReference?> pickBadgeSticker(
  BuildContext context,
  BadgeAccount account,
  bool Function() current,
) async {
  StickerStore.shared.loadIfNeeded();
  EmojiStore.shared.loadIfNeeded();
  final choice = await showGlassSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _Picker(),
  );
  if (choice == null || !current()) return null;
  StickerItem? item = choice is StickerItem ? choice : null;
  if (choice is String) {
    try {
      final r = await account.query({
        '@type': 'getAnimatedEmoji',
        'emoji': choice,
      });
      final sticker = r.obj('sticker');
      if (sticker != null) item = parseStickers([sticker]).firstOrNull;
    } catch (_) {
      /* Standard Unicode emoji are also usable offline. */
    }
    if (!current()) return null;
    if (item == null) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final text = TextPainter(
        text: TextSpan(text: choice, style: const TextStyle(fontSize: 350)),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(
        canvas,
        Offset((510 - text.width) / 2, (510 - text.height) / 2),
      );
      text.dispose();
      final picture = recorder.endRecording();
      final image = await picture.toImage(510, 510);
      picture.dispose();
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return await CommunityBadgeReference.prepare(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }
  }
  if (item == null) return null;
  final file = await account.query({
    '@type': 'downloadFile',
    'file_id': item.id,
    'priority': 32,
    'offset': 0,
    'limit': 0,
    'synchronous': true,
  });
  if (!current()) return null;
  final local = file.obj('local');
  final path = local?.str('path') ?? '';
  if (path.isEmpty || local?.boolean('is_downloading_completed') != true)
    throw const FormatException('download');
  return BadgeMediaImport.read(
    XFile(path),
    type: item.isAnimated
        ? 'tgs'
        : item.isVideo
        ? 'webm'
        : 'webp',
  );
}

class _Picker extends StatefulWidget {
  const _Picker();
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  bool emoji = false;
  String? pack;
  final stickers = StickerStore.shared;
  final icons = EmojiStore.shared;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .64,
      child: ListenableBuilder(
        listenable: Listenable.merge([stickers, icons]),
        builder: (context, _) {
          final groups = <String, ({String label, List<Object> entries})>{
            if (!emoji) ...{
              if (stickers.favorites.isNotEmpty)
                'fav': (
                  label: AppStrings.t('composerPickerFavorites'),
                  entries: stickers.favorites,
                ),
              for (final p in stickers.packs)
                if (p.id != StickerStore.favoritePackId)
                  's${p.id}': (label: p.title, entries: p.stickers),
            } else ...{
              for (final p in icons.customPacks)
                'e${p.id}': (label: p.title, entries: p.emoji),
              for (final c in EmojiCatalog.categories)
                c.name: (label: AppStrings.t(c.name), entries: c.emojis),
            },
          };
          final active = groups.containsKey(pack)
              ? pack
              : groups.keys
                        .where((id) => groups[id]!.entries.isNotEmpty)
                        .firstOrNull ??
                    groups.keys.firstOrNull;
          final entries = groups[active]?.entries ?? const [];
          return Column(
            children: [
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: false,
                    label: Text(AppStrings.t('composerPickerStickers')),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text(AppStrings.t('composerPickerEmoji')),
                  ),
                ],
                selected: {emoji},
                onSelectionChanged: (value) => setState(() {
                  emoji = value.first;
                  pack = null;
                }),
              ),
              if (groups.isNotEmpty)
                SizedBox(
                  height: 58,
                  child: ListView.separated(
                    key: ValueKey(emoji),
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: groups.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final key = groups.keys.elementAt(i);
                      return Center(
                        child: ChoiceChip(
                          showCheckmark: false,
                          label: Text(groups[key]!.label),
                          selected: active == key,
                          onSelected: (_) {
                            setState(() => pack = key);
                            if (!emoji && key.startsWith('s'))
                              stickers.loadPack(
                                int.parse(key.substring(1)),
                                userInitiated: true,
                              );
                          },
                        ),
                      );
                    },
                  ),
                ),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child:
                            stickers.loading ||
                                stickers.packs.any(
                                  (p) => 's${p.id}' == active && p.loading,
                                )
                            ? const CircularProgressIndicator.adaptive()
                            : TextButton(
                                onPressed: () {
                                  if (active != null &&
                                      active.startsWith('s')) {
                                    stickers.loadPack(
                                      int.parse(active.substring(1)),
                                      userInitiated: true,
                                    );
                                  } else {
                                    stickers.reloadInstalled();
                                  }
                                },
                                child: Text(
                                  AppStrings.t('badgeReloadStickers'),
                                ),
                              ),
                      )
                    : GridView.builder(
                        key: ValueKey(active),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: emoji ? 62 : 88,
                        ),
                        itemCount: entries.length,
                        itemBuilder: (ctx, i) {
                          final item = entries[i];
                          return InkWell(
                            onTap: () => Navigator.pop(context, item),
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: item is StickerItem
                                  ? StickerPreview(item: item)
                                  : Center(
                                      child: Text(
                                        item as String,
                                        style: const TextStyle(fontSize: 30),
                                      ),
                                    ),
                            ),
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  AppStrings.t('badgeWorkRights'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
