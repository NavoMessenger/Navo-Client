import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/custom_emoji.dart';
import '../chat/emoji_store.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/viewport_visibility.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';

enum _EmojiStatusSetOutcome { success, premiumRequired, failed }

class _CollectibleStatusOption {
  const _CollectibleStatusOption({
    required this.modelCustomEmojiId,
    required this.typePayload,
  });
  final int modelCustomEmojiId;
  final Map<String, dynamic> typePayload;
}

class _StatusPickerData {
  const _StatusPickerData({
    this.customIds = const [],
    this.collectibles = const [],
  });
  final List<int> customIds;
  final List<_CollectibleStatusOption> collectibles;
}

Future<void> showEmojiStatusPicker(
  BuildContext context, {
  required int currentStatusId,
}) async {
  EmojiStore.shared.loadIfNeeded();
  final optionsFuture = _statusOptions();
  await showFixedGlassSheet<void>(
    context: context,
    heightFraction: 0.6,
    builder: (sheetContext) {
      final c = sheetContext.colors;

      Future<void> finish(_EmojiStatusSetOutcome outcome) async {
        if (!sheetContext.mounted) return;
        Navigator.of(sheetContext).pop();
        if (!context.mounted || outcome == _EmojiStatusSetOutcome.success) {
          return;
        }
        showToast(
          context,
          AppStrings.t(
            outcome == _EmojiStatusSetOutcome.premiumRequired
                ? AppStringKeys.emojiStatusSetRequiresPremiumFailed
                : AppStringKeys.editProfileSaveFailed,
          ),
        );
      }

      Future<void> pickCustom(int id) async {
        await finish(await _setCustomEmojiStatus(id));
      }

      Future<void> pickCollectible(_CollectibleStatusOption opt) async {
        await finish(await _setCollectibleStatus(opt.typePayload));
      }

      Widget customGrid(List<int> ids) {
        if (ids.isEmpty) {
          return Center(
            child: Text(
              AppStrings.t(AppStringKeys.emojiStatusNoAvailableStatuses),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          );
        }
        return GridView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 64,
          ),
          itemCount: ids.length,
          itemBuilder: (context, index) {
            final id = ids[index];
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => pickCustom(id),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: CustomEmojiView(id: id, size: 34, color: c.textPrimary),
              ),
            );
          },
        );
      }

      var statusTab = 0;
      return DefaultTextStyle.merge(
        style: const TextStyle(decoration: TextDecoration.none),
        child: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: EmojiStore.shared,
            builder: (ctx, _) {
              final packs = EmojiStore.shared.customPacks;
              return StatefulBuilder(
                builder: (ctx2, setSheet) {
                  if (statusTab > packs.length) statusTab = 0;
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        child: Row(
                          children: [
                            Text(
                              AppStrings.t(AppStringKeys.emojiStatusSetTitle),
                              style: AppTextStyle.bodyLarge(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                            const Spacer(),
                            if (currentStatusId != 0)
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => pickCustom(0),
                                child: Text(
                                  AppStrings.t(AppStringKeys.emojiStatusClear),
                                  style: AppTextStyle.callout(
                                    context.colors.danger,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: statusTab == 0
                              ? FutureBuilder<_StatusPickerData>(
                                  future: optionsFuture,
                                  builder: (context, snap) {
                                    if (snap.connectionState !=
                                        ConnectionState.done) {
                                      return const Center(
                                        child: SizedBox(
                                          width: 24,
                                          height: 24,
                                          child:
                                              CircularProgressIndicator.adaptive(
                                                strokeWidth: 2,
                                              ),
                                        ),
                                      );
                                    }
                                    final data =
                                        snap.data ?? const _StatusPickerData();
                                    if (data.customIds.isEmpty &&
                                        data.collectibles.isEmpty &&
                                        packs.isEmpty) {
                                      return Center(
                                        child: Text(
                                          AppStrings.t(
                                            AppStringKeys
                                                .emojiStatusNoAvailableStatuses,
                                          ),
                                          style: AppTextStyle.footnote(
                                            c.textSecondary,
                                          ),
                                        ),
                                      );
                                    }
                                    return CustomScrollView(
                                      slivers: [
                                        if (data.collectibles.isNotEmpty) ...[
                                          SliverToBoxAdapter(
                                            child: Padding(
                                              padding: const EdgeInsets.only(
                                                top: 4,
                                                bottom: 8,
                                              ),
                                              child: Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .giftStatusCollectibles,
                                                ),
                                                style: AppTextStyle.footnote(
                                                  c.textSecondary,
                                                  weight:
                                                      AppTextWeight.semibold,
                                                ),
                                              ),
                                            ),
                                          ),
                                          SliverGrid(
                                            gridDelegate:
                                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                                  maxCrossAxisExtent: 64,
                                                ),
                                            delegate: SliverChildBuilderDelegate(
                                              (context, index) {
                                                final opt =
                                                    data.collectibles[index];
                                                return GestureDetector(
                                                  behavior:
                                                      HitTestBehavior.opaque,
                                                  onTap: () =>
                                                      pickCollectible(opt),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.all(5),
                                                    child: ViewportVisibility(
                                                      useGlobalBounds: true,
                                                      builder:
                                                          (
                                                            context,
                                                            visible,
                                                          ) => CustomEmojiView(
                                                            id: opt
                                                                .modelCustomEmojiId,
                                                            size: 34,
                                                            forceAnimate: true,
                                                            active: visible,
                                                            lazyLoad: true,
                                                            gift: true,
                                                          ),
                                                    ),
                                                  ),
                                                );
                                              },
                                              childCount:
                                                  data.collectibles.length,
                                            ),
                                          ),
                                          SliverToBoxAdapter(
                                            child: Padding(
                                              padding: const EdgeInsets.only(
                                                top: 10,
                                                bottom: 6,
                                              ),
                                              child: Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .emojiStatusSetTitle,
                                                ),
                                                style: AppTextStyle.footnote(
                                                  c.textSecondary,
                                                  weight:
                                                      AppTextWeight.semibold,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        SliverGrid(
                                          gridDelegate:
                                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                                maxCrossAxisExtent: 64,
                                              ),
                                          delegate: SliverChildBuilderDelegate((
                                            context,
                                            index,
                                          ) {
                                            final id = data.customIds[index];
                                            return GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () => pickCustom(id),
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  5,
                                                ),
                                                child: CustomEmojiView(
                                                  id: id,
                                                  size: 34,
                                                  color: c.textPrimary,
                                                ),
                                              ),
                                            );
                                          }, childCount: data.customIds.length),
                                        ),
                                      ],
                                    );
                                  },
                                )
                              : customGrid([
                                  for (final e in packs[statusTab - 1].emoji)
                                    if (e.customEmojiId != 0) e.customEmojiId,
                                ]),
                        ),
                      ),
                      if (packs.isNotEmpty)
                        _statusTabStrip(
                          c,
                          packs,
                          statusTab,
                          (i) => setSheet(() => statusTab = i),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      );
    },
  );
}

Future<_StatusPickerData> _statusOptions() async {
  final ids = <int>[];
  for (final type in const [
    'getThemedEmojiStatuses',
    'getDefaultEmojiStatuses',
  ]) {
    try {
      final res = await TdClient.shared.query({'@type': type});
      for (final s
          in res.objects('emoji_statuses') ?? const <Map<String, dynamic>>[]) {
        final id =
            s.int64('custom_emoji_id') ??
            s.obj('type')?.int64('custom_emoji_id');
        if (id != null && id != 0) ids.add(id);
      }
      for (final id in res.int64Array('custom_emoji_ids') ?? const <int>[]) {
        if (id != 0) ids.add(id);
      }
    } catch (_) {}
    if (ids.isNotEmpty) break;
  }

  final collectibles = <_CollectibleStatusOption>[];
  try {
    final res = await TdClient.shared.query({
      '@type': 'getUpgradedGiftEmojiStatuses',
    });
    for (final s
        in res.objects('emoji_statuses') ?? const <Map<String, dynamic>>[]) {
      final type = s.obj('type') ?? s;
      if (type.type != 'emojiStatusTypeUpgradedGift') continue;
      final modelId = type.int64('model_custom_emoji_id') ?? 0;
      if (modelId == 0) continue;
      collectibles.add(
        _CollectibleStatusOption(
          modelCustomEmojiId: modelId,
          typePayload: Map<String, dynamic>.from(type),
        ),
      );
    }
  } catch (_) {}

  return _StatusPickerData(
    customIds: ids.toSet().toList(),
    collectibles: collectibles,
  );
}

Future<_EmojiStatusSetOutcome> _setCustomEmojiStatus(int id) async {
  if (id != 0 && !EmojiStore.shared.isPremium) {
    return _EmojiStatusSetOutcome.premiumRequired;
  }
  try {
    await TdClient.shared.query({
      '@type': 'setEmojiStatus',
      'emoji_status': id == 0
          ? null
          : {
              '@type': 'emojiStatus',
              'type': {
                '@type': 'emojiStatusTypeCustomEmoji',
                'custom_emoji_id': id,
              },
              'expiration_date': 0,
            },
    });
    return _EmojiStatusSetOutcome.success;
  } catch (e) {
    final message = e is TdError ? e.message.toLowerCase() : '';
    if (message.contains('premium')) {
      return _EmojiStatusSetOutcome.premiumRequired;
    }
    return _EmojiStatusSetOutcome.failed;
  }
}

Future<_EmojiStatusSetOutcome> _setCollectibleStatus(
  Map<String, dynamic> typePayload,
) async {
  try {
    await TdClient.shared.query({
      '@type': 'setEmojiStatus',
      'emoji_status': {
        '@type': 'emojiStatus',
        'type': typePayload,
        'expiration_date': 0,
      },
    });
    return _EmojiStatusSetOutcome.success;
  } catch (e) {
    final message = e is TdError ? e.message.toLowerCase() : '';
    if (message.contains('premium')) {
      return _EmojiStatusSetOutcome.premiumRequired;
    }
    return _EmojiStatusSetOutcome.failed;
  }
}

Widget _statusTabStrip(
  dynamic c,
  List<CustomEmojiPack> packs,
  int selected,
  ValueChanged<int> onTap,
) {
  Widget tab(int i, Widget child) {
    final active = i == selected;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(i),
      child: Container(
        width: 42,
        height: 42,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: active ? c.searchFill : null,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }

  return Container(
    height: 54,
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: c.divider, width: 0.5)),
    ),
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      children: [
        tab(
          0,
          AppIcon(
            HeroAppIcons.solidStar,
            size: 22,
            color: selected == 0 ? c.action : c.textSecondary,
          ),
        ),
        for (var i = 0; i < packs.length; i++)
          tab(i + 1, _packTabIcon(packs[i], c)),
      ],
    ),
  );
}

Widget _packTabIcon(CustomEmojiPack pack, dynamic c) {
  final withId = pack.emoji.where((e) => e.customEmojiId != 0).toList();
  if (withId.isNotEmpty) {
    return CustomEmojiView(
      id: withId.first.customEmojiId,
      size: 26,
      color: c.textPrimary,
    );
  }
  if (pack.cover != null) {
    return SizedBox(
      width: 26,
      height: 26,
      child: TDImage(photo: pack.cover, cornerRadius: 4),
    );
  }
  return AppIcon(HeroAppIcons.tableCells, size: 22, color: c.textSecondary);
}
