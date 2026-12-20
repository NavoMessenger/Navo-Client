//
//  composer_media_picker.dart
//
//  Unified Telegram-style emoji / sticker / GIF picker for the composer:
//  continuous multi-section scroll with lazy pack load, strip ↔ scroll sync,
//  and GIF next_offset pagination. Desktop Overlay + mobile IME replacement.
//

import 'package:navo/components/section_label.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/visual_activity.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/viewport_visibility.dart';
import '../components/auto_pagination_trigger.dart';
import '../media/media_session_coordinator.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import 'candidate_animation_coordinator.dart';
import 'custom_emoji.dart';
import 'tgs_composition_repository.dart';
import 'emoji_catalog.dart';
import 'emoji_store.dart';
import 'gif_store.dart';
import 'gif_thumb_view.dart';
import 'sticker_item.dart';
import 'sticker_preview.dart';
import 'sticker_set_detail_view.dart';
import 'sticker_store.dart';

enum ComposerMediaPickerTab { emoji, stickers, gif }

/// Emotion shortcuts shown under search (Telegram Desktop–style).
const _emotionEmojis = <String>[
  '😀',
  '😍',
  '😂',
  '😎',
  '🤔',
  '😢',
  '😡',
  '👍',
  '👎',
  '❤️',
  '🔥',
  '🎉',
  '💩',
  '👻',
];

class ComposerMediaPicker extends StatefulWidget {
  const ComposerMediaPicker({
    super.key,
    required this.chatId,
    required this.onInsertEmoji,
    required this.onInsertCustomEmoji,
    required this.onSendSticker,
    required this.onSendGif,
    this.onClose,
    this.initialTab = ComposerMediaPickerTab.emoji,
    this.allowedTabs = ComposerMediaPickerTab.values,
    this.height = 380,
    this.showBottomTabs = true,
  }) : assert(allowedTabs.length > 0);

  final int chatId;
  final ValueChanged<String> onInsertEmoji;
  final void Function(int customEmojiId, String emoji) onInsertCustomEmoji;
  final ValueChanged<StickerItem> onSendSticker;
  final ValueChanged<GifItem> onSendGif;
  final VoidCallback? onClose;
  final ComposerMediaPickerTab initialTab;
  final List<ComposerMediaPickerTab> allowedTabs;
  final double height;
  final bool showBottomTabs;

  @override
  State<ComposerMediaPicker> createState() => _ComposerMediaPickerState();
}

class _ComposerMediaPickerState extends State<ComposerMediaPicker>
    with WidgetsBindingObserver {
  late ComposerMediaPickerTab _tab;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _debounce;
  final _candidateAnimations = CandidateAnimationCoordinator();

  final _emojiScroll = ScrollController();
  final _stickerScroll = ScrollController();
  final _gifScroll = ScrollController();

  final Map<String, GlobalKey> _emojiKeys = {};
  final Map<int, GlobalKey> _stickerKeys = {};
  final GlobalKey _gifSavedKey = GlobalKey();
  final GlobalKey _gifTrendKey = GlobalKey();

  /// Emoji section id: 'recent' | 'c$i' | pack id string.
  String _emojiSection = 'recent';

  /// Stickers: pack id (favorites / recent / installed).
  int? _stickerPackId;

  /// GIF strip: 'saved' | 'trend'
  String _gifSection = 'trend';

  String _emotion = '';
  bool _ignoreScrollSync = false;
  bool _candidateForeground = true;
  int _candidatePlaybackGeneration = 0;

  GlobalKey _emojiKey(String id) =>
      _emojiKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'emoji-$id'));
  GlobalKey _stickerKey(int id) =>
      _stickerKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'sticker-$id'));

  @override
  void initState() {
    super.initState();
    _tab = widget.allowedTabs.contains(widget.initialTab)
        ? widget.initialTab
        : widget.allowedTabs.first;
    WidgetsBinding.instance.addObserver(this);
    EmojiStore.shared.addListener(_onStore);
    StickerStore.shared.addListener(_onStore);
    GifStore.shared.addListener(_onStore);
    _emojiScroll.addListener(_onEmojiScroll);
    _stickerScroll.addListener(_onStickerScroll);
    _gifScroll.addListener(_onGifScroll);
    EmojiStore.shared.loadIfNeeded();
    StickerStore.shared.loadIfNeeded();
    GifStore.shared.loadSavedIfNeeded();
    if (_tab == ComposerMediaPickerTab.stickers) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final packs = StickerStore.shared.packs;
        if (packs.isNotEmpty) _lazyLoadStickersNear(packs.first.id);
      });
    }
    if (_tab == ComposerMediaPickerTab.gif) {
      unawaited(GifStore.shared.search('', chatId: widget.chatId));
    }
    if (EmojiStore.shared.recent.isEmpty) {
      _emojiSection = 'c0';
    }
  }

  @override
  void didUpdateWidget(ComposerMediaPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.allowedTabs.contains(_tab) && widget.allowedTabs.isNotEmpty) {
      _setTab(widget.allowedTabs.first);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _candidatePlaybackGeneration++;
    _candidateAnimations.dispose();
    _trimCandidateResources();
    _emojiScroll.removeListener(_onEmojiScroll);
    _stickerScroll.removeListener(_onStickerScroll);
    _gifScroll.removeListener(_onGifScroll);
    _emojiScroll.dispose();
    _stickerScroll.dispose();
    _gifScroll.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    EmojiStore.shared.removeListener(_onStore);
    StickerStore.shared.removeListener(_onStore);
    GifStore.shared.removeListener(_onStore);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = isVisualForegroundLifecycle(state);
    if (_candidateForeground != foreground && mounted) {
      setState(() => _candidateForeground = foreground);
    }
    if (!foreground) {
      _candidatePlaybackGeneration++;
      _candidateAnimations.setEnabled(false);
      _trimCandidateResources();
    } else if (_tab != ComposerMediaPickerTab.emoji) {
      _scheduleCandidateResume();
    }
  }

  void _onStore() {
    if (!mounted) return;
    setState(() {});
  }

  void _setTab(ComposerMediaPickerTab tab) {
    if (!widget.allowedTabs.contains(tab)) return;
    if (_tab == tab) return;
    _candidatePlaybackGeneration++;
    _candidateAnimations.clear();
    _candidateAnimations.setEnabled(false);
    _trimCandidateResources();
    setState(() {
      _tab = tab;
      _searchCtrl.clear();
      _emotion = '';
      StickerStore.shared.clearSearch();
      GifStore.shared.clearSearch();
    });
    if (tab != ComposerMediaPickerTab.emoji && _candidateForeground) {
      _scheduleCandidateResume();
    }
    if (tab == ComposerMediaPickerTab.stickers) {
      final packs = StickerStore.shared.packs;
      if (packs.isNotEmpty) _lazyLoadStickersNear(packs.first.id);
    }
    if (tab == ComposerMediaPickerTab.gif) {
      GifStore.shared.loadSavedIfNeeded();
      unawaited(GifStore.shared.search('', chatId: widget.chatId));
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      final q = value.trim();
      switch (_tab) {
        case ComposerMediaPickerTab.stickers:
          unawaited(
            StickerStore.shared.searchStickers(
              query: q,
              emotionEmoji: _emotion,
              chatId: widget.chatId,
            ),
          );
        case ComposerMediaPickerTab.gif:
          unawaited(GifStore.shared.search(q, chatId: widget.chatId));
        case ComposerMediaPickerTab.emoji:
          setState(() {});
      }
    });
  }

  void _setEmotion(String emoji) {
    final next = _emotion == emoji ? '' : emoji;
    setState(() => _emotion = next);
    if (_tab == ComposerMediaPickerTab.stickers) {
      unawaited(
        StickerStore.shared.searchStickers(
          query: _searchCtrl.text,
          emotionEmoji: next,
          chatId: widget.chatId,
        ),
      );
    } else if (_tab == ComposerMediaPickerTab.emoji) {
      setState(() {});
    }
  }

  // MARK: - Scroll ↔ strip sync

  void _onEmojiScroll() => _syncEmojiFromScroll();
  void _onStickerScroll() {
    _markCandidateScroll();
    _syncStickerFromScroll();
  }

  void _onGifScroll() {
    _markCandidateScroll();
    _syncGifFromScroll();
    _maybeLoadMoreGifs();
  }

  void _markCandidateScroll() {
    // ViewportVisibility removes offscreen candidates synchronously enough for
    // the shared renderer. Do not blank every visible preview while scrolling:
    // there is no longer a per-widget native player queue to drain.
  }

  void _scheduleCandidateResume() {
    final generation = ++_candidatePlaybackGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _candidatePlaybackGeneration ||
          !_candidateForeground ||
          _tab == ComposerMediaPickerTab.emoji) {
        return;
      }
      _candidateAnimations.setEnabled(true);
    });
  }

  void _trimCandidateResources() {
    unawaited(MediaSessionCoordinator.shared.releaseChatPreviewSessions());
    TgsCompositionRepository.shared.clearInactive();
  }

  void _sendGifCandidate(GifItem item) {
    widget.onSendGif(item);
  }

  void _syncEmojiFromScroll() {
    if (_ignoreScrollSync || !_emojiScroll.hasClients) return;
    final ids = _emojiSectionIds();
    if (ids.isEmpty) return;
    final active = _activeSectionId(
      scroll: _emojiScroll,
      keys: [for (final id in ids) (id, _emojiKey(id))],
    );
    if (active != null && active != _emojiSection) {
      setState(() => _emojiSection = active);
    }
  }

  void _syncStickerFromScroll() {
    if (_ignoreScrollSync || !_stickerScroll.hasClients) return;
    final packs = StickerStore.shared.packs;
    if (packs.isEmpty) return;
    final active = _activeSectionId(
      scroll: _stickerScroll,
      keys: [for (final p in packs) (p.id, _stickerKey(p.id))],
    );
    if (active != null && active != _stickerPackId) {
      setState(() => _stickerPackId = active);
    }
    _lazyLoadStickersNear(active ?? packs.first.id);
  }

  void _syncGifFromScroll() {
    if (_ignoreScrollSync || !_gifScroll.hasClients) return;
    final keys = <(String, GlobalKey)>[];
    if (GifStore.shared.saved.isNotEmpty && _searchCtrl.text.trim().isEmpty) {
      keys.add(('saved', _gifSavedKey));
    }
    keys.add(('trend', _gifTrendKey));
    final active = _activeSectionId(scroll: _gifScroll, keys: keys);
    if (active != null && active != _gifSection) {
      setState(() => _gifSection = active);
    }
  }

  T? _activeSectionId<T>({
    required ScrollController scroll,
    required List<(T, GlobalKey)> keys,
  }) {
    if (!scroll.hasClients || keys.isEmpty) return null;
    final offset = scroll.offset;
    T active = keys.first.$1;
    for (final (id, key) in keys) {
      final ctx = key.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      try {
        final viewport = RenderAbstractViewport.of(box);
        final revealed = viewport.getOffsetToReveal(box, 0).offset;
        if (revealed <= offset + 56) {
          active = id;
        }
      } catch (_) {}
    }
    return active;
  }

  void _lazyLoadStickersNear(int activeId) {
    final packs = StickerStore.shared.packs;
    final idx = packs.indexWhere((p) => p.id == activeId);
    if (idx < 0) return;
    for (var i = idx; i < packs.length && i <= idx + 2; i++) {
      final p = packs[i];
      if (p.id > 0 && !p.loaded) {
        unawaited(StickerStore.shared.loadPack(p.id));
      }
    }
  }

  void _maybeLoadMoreGifs() {
    if (!_gifScroll.hasClients) return;
    if (GifStore.shared.loadMoreFailed) return;
    final pos = _gifScroll.position;
    if (pos.pixels < pos.maxScrollExtent - 240) return;
    if (!GifStore.shared.canLoadMore) return;
    unawaited(GifStore.shared.loadMore(chatId: widget.chatId));
  }

  Future<void> _scrollToKey(
    ScrollController scroll,
    GlobalKey key, {
    VoidCallback? after,
  }) async {
    final ctx = key.currentContext;
    if (ctx == null) return;
    _ignoreScrollSync = true;
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    if (mounted) after?.call();
    await Future<void>.delayed(const Duration(milliseconds: 240));
    _ignoreScrollSync = false;
  }

  List<String> _emojiSectionIds() {
    final ids = <String>[];
    final store = EmojiStore.shared;
    final recent = _filteredRecent(store.recent);
    if (recent.isNotEmpty) ids.add('recent');
    for (var i = 0; i < EmojiCatalog.categories.length; i++) {
      final emojis = _filteredUnicode(EmojiCatalog.categories[i].emojis);
      if (emojis.isNotEmpty) ids.add('c$i');
    }
    for (final pack in store.customPacks) {
      final items = _filteredCustom(pack.emoji);
      if (items.isNotEmpty) ids.add('${pack.id}');
    }
    return ids;
  }

  List<String> _filteredRecent(List<String> recent) {
    var out = recent;
    final query = _searchCtrl.text.trim().toLowerCase();
    if (query.isNotEmpty) {
      out = out.where((e) => e.contains(query)).toList();
    }
    if (_emotion.isNotEmpty) {
      out = out.where((e) => e.contains(_emotion)).toList();
    }
    return out;
  }

  List<String> _filteredUnicode(List<String> emojis) {
    var out = emojis;
    final query = _searchCtrl.text.trim().toLowerCase();
    if (_emotion.isNotEmpty) {
      out = out.where((e) => e.contains(_emotion)).toList();
    }
    if (query.isNotEmpty) {
      out = out.where((e) => e.contains(query)).toList();
    }
    return out;
  }

  List<StickerItem> _filteredCustom(List<StickerItem> items) {
    if (_emotion.isEmpty) return items;
    return items.where((e) => e.emoji.contains(_emotion)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final compact = widget.height < 230;
    final ultraCompact = widget.height < 150;
    // Give the picker the same opaque reading surface in the composer and
    // in the anchored desktop popup.
    return Material(
      color: opaqueSurfaceColor(context, elevated: true),
      child: SizedBox(
        height: widget.height,
        child: Column(
          children: [
            if (!ultraCompact) _packStrip(c),
            if (!ultraCompact) _searchRow(c),
            if (!compact && _tab != ComposerMediaPickerTab.gif) _emotionRow(c),
            Expanded(child: _content(c)),
            if (widget.showBottomTabs && widget.height >= 48) _bottomTabs(c),
          ],
        ),
      ),
    );
  }

  // MARK: - Pack strips

  Widget _packStrip(AppColors c) {
    return SizedBox(
      height: 48,
      child: switch (_tab) {
        ComposerMediaPickerTab.emoji => _emojiPackStrip(c),
        ComposerMediaPickerTab.stickers => _stickerPackStrip(c),
        ComposerMediaPickerTab.gif => _gifPackStrip(c),
      },
    );
  }

  Widget _emojiPackStrip(AppColors c) {
    final store = EmojiStore.shared;
    const cats = EmojiCatalog.categories;
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      children: [
        _stripIcon(
          selected: _emojiSection == 'recent',
          onTap: () => _jumpEmoji('recent'),
          child: AppIcon(
            HeroAppIcons.clock,
            size: 18,
            color: _emojiSection == 'recent'
                ? context.colors.action
                : c.textSecondary,
          ),
        ),
        for (var i = 0; i < cats.length; i++)
          _stripIcon(
            selected: _emojiSection == 'c$i',
            onTap: () => _jumpEmoji('c$i'),
            child: Text(
              cats[i].emojis.isNotEmpty ? cats[i].emojis.first : '•',
              style: const TextStyle(fontSize: 18),
            ),
          ),
        for (final pack in store.customPacks)
          _stripIcon(
            selected: _emojiSection == '${pack.id}',
            onTap: () => _jumpEmoji('${pack.id}'),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (pack.emoji.isNotEmpty &&
                    pack.emoji.first.customEmojiId != 0)
                  CustomEmojiView(
                    id: pack.emoji.first.customEmojiId,
                    size: 26,
                    color: c.textPrimary,
                    static: true,
                  )
                else
                  const Text('✨', style: TextStyle(fontSize: 18)),
                if (!store.isPremium)
                  Positioned(
                    right: -4,
                    bottom: -2,
                    child: AppIcon(
                      HeroAppIcons.lock,
                      size: 10,
                      color: c.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  void _jumpEmoji(String id) {
    setState(() => _emojiSection = id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_scrollToKey(_emojiScroll, _emojiKey(id)));
    });
  }

  Widget _stickerPackStrip(AppColors c) {
    final packs = StickerStore.shared.packs;
    final active = _stickerPackId ?? (packs.isNotEmpty ? packs.first.id : null);
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      children: [
        _stripIcon(
          selected: false,
          onTap: () => unawaited(_openTrendingPacks()),
          child: AppIcon(HeroAppIcons.plus, size: 18, color: c.textSecondary),
        ),
        for (final pack in packs)
          _stripIcon(
            selected: active == pack.id,
            onTap: () => unawaited(_jumpSticker(pack.id)),
            child: pack.id == StickerStore.favoritePackId
                ? AppIcon(
                    HeroAppIcons.heart,
                    size: 18,
                    color: active == pack.id
                        ? context.colors.action
                        : c.textSecondary,
                  )
                : pack.id == StickerStore.recentPackId
                ? AppIcon(
                    HeroAppIcons.clock,
                    size: 18,
                    color: active == pack.id
                        ? context.colors.action
                        : c.textSecondary,
                  )
                : (pack.cover != null
                      ? StickerPreview(item: pack.cover!, staticOnly: true)
                      : AppIcon(
                          HeroAppIcons.grip,
                          size: 18,
                          color: c.textSecondary,
                        )),
          ),
      ],
    );
  }

  Future<void> _jumpSticker(int id) async {
    StickerStore.shared.clearSearch();
    if (_searchCtrl.text.isNotEmpty) _searchCtrl.clear();
    setState(() => _stickerPackId = id);
    StickerPack? pack;
    for (final p in StickerStore.shared.packs) {
      if (p.id == id) {
        pack = p;
        break;
      }
    }
    if (pack != null && pack.id > 0 && !pack.loaded) {
      await StickerStore.shared.loadPack(pack.id, userInitiated: pack.failed);
    }
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_scrollToKey(_stickerScroll, _stickerKey(id)));
    });
  }

  Widget _gifPackStrip(AppColors c) {
    final saved = GifStore.shared.saved;
    final querying = _searchCtrl.text.trim().isNotEmpty;
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      children: [
        if (saved.isNotEmpty && !querying)
          _stripIcon(
            selected: _gifSection == 'saved',
            onTap: () {
              setState(() => _gifSection = 'saved');
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                unawaited(_scrollToKey(_gifScroll, _gifSavedKey));
              });
            },
            child: AppIcon(
              HeroAppIcons.heart,
              size: 18,
              color: _gifSection == 'saved'
                  ? context.colors.action
                  : c.textSecondary,
            ),
          ),
        _stripIcon(
          selected: _gifSection == 'trend' || querying,
          onTap: () {
            if (querying) {
              _searchCtrl.clear();
              unawaited(GifStore.shared.search('', chatId: widget.chatId));
            }
            setState(() => _gifSection = 'trend');
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              unawaited(_scrollToKey(_gifScroll, _gifTrendKey));
            });
          },
          child: AppIcon(
            HeroAppIcons.magnifyingGlass,
            size: 18,
            color: (_gifSection == 'trend' || querying)
                ? context.colors.action
                : c.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _stripIcon({
    required bool selected,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return DesktopClickable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: selected ? context.colors.searchFill : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: SizedBox(width: 28, height: 28, child: Center(child: child)),
      ),
    );
  }

  Widget _searchRow(AppColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      child: SizedBox(
        height: 34,
        child: TextField(
          controller: _searchCtrl,
          focusNode: _searchFocus,
          onChanged: _onSearchChanged,
          style: AppTextStyle.callout(c.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: glassFieldFill(context),
            hintText: AppStrings.t(AppStringKeys.composerPickerSearch),
            hintStyle: AppTextStyle.callout(glassFieldHintColor(context)),
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 8, right: 4),
              child: AppIcon(
                HeroAppIcons.magnifyingGlass,
                size: 16,
                color: c.textSecondary,
              ),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 28),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
  }

  Widget _emotionRow(AppColors c) {
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (final e in _emotionEmojis)
            DesktopClickable(
              onTap: () => _setEmotion(e),
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(
                  color: _emotion == e ? c.searchFill : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.small),
                ),
                child: Text(e, style: const TextStyle(fontSize: 18)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _content(AppColors c) {
    return switch (_tab) {
      ComposerMediaPickerTab.emoji => _emojiContent(c),
      ComposerMediaPickerTab.stickers => _stickerContent(c),
      ComposerMediaPickerTab.gif => _gifContent(c),
    };
  }

  // MARK: - Emoji continuous scroll

  Widget _emojiContent(AppColors c) {
    final store = EmojiStore.shared;
    final slivers = <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: 4)),
    ];

    final recent = _filteredRecent(store.recent);
    if (recent.isNotEmpty) {
      slivers.addAll(
        _emojiUnicodeSection(
          key: _emojiKey('recent'),
          title: AppStrings.t(AppStringKeys.composerPickerRecent),
          emojis: recent,
          c: c,
        ),
      );
    }

    for (var i = 0; i < EmojiCatalog.categories.length; i++) {
      final cat = EmojiCatalog.categories[i];
      final emojis = _filteredUnicode(cat.emojis);
      if (emojis.isEmpty) continue;
      slivers.addAll(
        _emojiUnicodeSection(
          key: _emojiKey('c$i'),
          title: cat.name.l10n(context),
          emojis: emojis,
          c: c,
        ),
      );
    }

    for (final pack in store.customPacks) {
      final items = _filteredCustom(pack.emoji);
      if (items.isEmpty) continue;
      slivers.add(
        SliverToBoxAdapter(
          key: _emojiKey('${pack.id}'),
          child: _sectionTitle(pack.title, c),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 52,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final item = items[index];
              return ViewportVisibility(
                useGlobalBounds: true,
                builder: (context, visible) => DesktopClickable(
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  onTap: item.customEmojiId == 0
                      ? null
                      : () => widget.onInsertCustomEmoji(
                          item.customEmojiId,
                          item.emoji,
                        ),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: item.customEmojiId != 0
                        ? CustomEmojiView(
                            id: item.customEmojiId,
                            size: 34,
                            color: c.textPrimary,
                            active: visible && _candidateForeground,
                            lazyLoad: true,
                          )
                        : const SizedBox(),
                  ),
                ),
              );
            }, childCount: items.length),
          ),
        ),
      );
    }

    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 8)));

    if (slivers.length <= 2) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.composerNoEmoji),
          style: AppTextStyle.footnote(c.textSecondary),
        ),
      );
    }

    return CustomScrollView(controller: _emojiScroll, slivers: slivers);
  }

  List<Widget> _emojiUnicodeSection({
    required GlobalKey key,
    required String title,
    required List<String> emojis,
    required AppColors c,
  }) {
    return [
      SliverToBoxAdapter(key: key, child: _sectionTitle(title, c)),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 52,
          ),
          delegate: SliverChildBuilderDelegate((context, index) {
            final emoji = emojis[index];
            return DesktopClickable(
              borderRadius: BorderRadius.circular(AppRadius.control),
              onTap: () {
                EmojiStore.shared.recordRecent(emoji);
                widget.onInsertEmoji(emoji);
              },
              child: Center(
                child: Text(
                  emoji,
                  style: const TextStyle(fontSize: AppTextSize.pageTitle),
                ),
              ),
            );
          }, childCount: emojis.length),
        ),
      ),
    ];
  }

  // MARK: - Sticker continuous scroll

  Widget _stickerContent(AppColors c) {
    final store = StickerStore.shared;
    final searching = _searchCtrl.text.trim().isNotEmpty || _emotion.isNotEmpty;

    if (searching) {
      if (store.searching && store.searchResults.isEmpty) {
        return const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2),
          ),
        );
      }
      return _stickerSearchGrid(store.searchResults, c);
    }

    final packs = store.packs;
    if (packs.isEmpty) {
      if (store.installedSetsFailed) {
        return Center(
          child: TextButton.icon(
            onPressed: () => unawaited(store.reloadInstalled()),
            icon: const Icon(NavoGlyph.arrowsRotate, size: 18),
            label: Text(AppStrings.t(AppStringKeys.resourceCatalogRetry)),
          ),
        );
      }
      return Center(
        child: Text(
          store.loading
              ? AppStrings.t(AppStringKeys.composerLoadingEmoji)
              : AppStrings.t(AppStringKeys.composerNoEmoji),
          style: AppTextStyle.footnote(c.textSecondary),
        ),
      );
    }

    final slivers = <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: 4)),
    ];

    for (final pack in packs) {
      slivers.add(
        SliverToBoxAdapter(
          key: _stickerKey(pack.id),
          child: _sectionTitle(pack.title, c),
        ),
      );
      if (!pack.loaded && pack.stickers.isEmpty) {
        slivers.add(
          SliverToBoxAdapter(
            child: ViewportVisibility(
              onVisibilityChanged: (visible) {
                if (visible && !pack.loading && !pack.failed) {
                  unawaited(StickerStore.shared.loadPack(pack.id));
                }
              },
              builder: (context, visible) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: pack.failed
                      ? TextButton.icon(
                          onPressed: () => unawaited(
                            StickerStore.shared.loadPack(
                              pack.id,
                              userInitiated: true,
                            ),
                          ),
                          icon: const Icon(NavoGlyph.arrowsRotate, size: 18),
                          label: Text(
                            AppStrings.t(AppStringKeys.resourceCatalogRetry),
                          ),
                        )
                      : const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        ),
                ),
              ),
            ),
          ),
        );
        continue;
      }
      final stickers = pack.stickers;
      if (stickers.isEmpty) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
              child: Text(
                AppStrings.t(AppStringKeys.composerNoEmoji),
                style: AppTextStyle.footnote(c.textSecondary),
              ),
            ),
          ),
        );
        continue;
      }
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 80,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final item = stickers[index];
              return _stickerCandidate(
                item,
                candidateId: 'pack:${pack.id}:${item.id}:$index',
              );
            }, childCount: stickers.length),
          ),
        ),
      );
    }

    if (store.installedSetsFailed) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: TextButton.icon(
                onPressed: () => unawaited(store.reloadInstalled()),
                icon: const Icon(NavoGlyph.arrowsRotate, size: 18),
                label: Text(AppStrings.t(AppStringKeys.resourceCatalogRetry)),
              ),
            ),
          ),
        ),
      );
    }

    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 8)));
    return CustomScrollView(controller: _stickerScroll, slivers: slivers);
  }

  Widget _stickerSearchGrid(List<StickerItem> stickers, AppColors c) {
    if (stickers.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.composerNoEmoji),
          style: AppTextStyle.footnote(c.textSecondary),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(10),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 80,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: stickers.length,
      itemBuilder: (context, i) {
        final item = stickers[i];
        return _stickerCandidate(item, candidateId: 'search:${item.id}:$i');
      },
    );
  }

  // MARK: - GIF continuous + pagination

  Widget _gifContent(AppColors c) {
    final store = GifStore.shared;
    final query = _searchCtrl.text.trim();
    final showSaved = query.isEmpty && store.saved.isNotEmpty;
    final trend = store.searchResults;

    if ((store.loadingSaved || store.searching) &&
        !showSaved &&
        trend.isEmpty) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator.adaptive(strokeWidth: 2),
        ),
      );
    }

    if (!showSaved && trend.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.composerPickerGifEmpty),
          style: AppTextStyle.footnote(c.textSecondary),
        ),
      );
    }

    final slivers = <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: 4)),
    ];

    if (showSaved) {
      slivers.add(
        SliverToBoxAdapter(
          key: _gifSavedKey,
          child: _sectionTitle(
            AppStrings.t(AppStringKeys.composerPickerFavorites),
            c,
          ),
        ),
      );
      slivers.add(_gifSliverGrid(store.saved));
    }

    slivers.add(
      SliverToBoxAdapter(
        key: _gifTrendKey,
        child: _sectionTitle(
          query.isEmpty
              ? AppStrings.t(AppStringKeys.composerPickerGif)
              : AppStrings.t(AppStringKeys.composerPickerSearch),
          c,
        ),
      ),
    );
    if (trend.isEmpty && store.searching) {
      slivers.add(
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              ),
            ),
          ),
        ),
      );
    } else if (trend.isNotEmpty) {
      slivers.add(_gifSliverGrid(trend));
    } else {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
            child: Text(
              AppStrings.t(AppStringKeys.composerPickerGifEmpty),
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
        ),
      );
    }

    if (store.loadingMore || store.canLoadMore || store.loadMoreFailed) {
      slivers.add(
        SliverToBoxAdapter(
          child: AutoPaginationTrigger(
            hasMore: store.canLoadMore || store.loadMoreFailed,
            loading: store.loadingMore,
            failed: store.loadMoreFailed,
            pageKey: store.paginationKey,
            onLoadMore: () => store.loadMore(chatId: widget.chatId),
            onRetry: () => unawaited(store.loadMore(chatId: widget.chatId)),
          ),
        ),
      );
    }

    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 8)));
    return CustomScrollView(controller: _gifScroll, slivers: slivers);
  }

  Widget _gifSliverGrid(List<GifItem> items) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 132,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          childAspectRatio: 1.15,
        ),
        delegate: SliverChildBuilderDelegate((context, i) {
          final item = items[i];
          final id =
              'gif:${item.id}:${item.inlineQueryId ?? 0}:${item.resultId ?? i}';
          return CandidatePlaybackRegion(
            coordinator: _candidateAnimations,
            candidateId: id,
            kind: CandidateAnimationKind.gif,
            builder: (context, active) => DesktopClickable(
              borderRadius: BorderRadius.circular(AppRadius.control),
              onTap: () => _sendGifCandidate(item),
              child: GifThumbView(item: item, active: active),
            ),
          );
        }, childCount: items.length),
      ),
    );
  }

  Widget _stickerCandidate(StickerItem item, {required Object candidateId}) {
    Widget preview(bool active) => DesktopClickable(
      borderRadius: BorderRadius.circular(AppRadius.control),
      onTap: () => widget.onSendSticker(item),
      child: StickerPreview(
        item: item,
        active: active,
        owner: MediaSessionOwner.chatPreview,
      ),
    );

    if (item.isVideo) {
      return CandidatePlaybackRegion(
        coordinator: _candidateAnimations,
        candidateId: candidateId,
        kind: CandidateAnimationKind.videoSticker,
        builder: (context, active) => preview(active),
      );
    }
    if (item.isAnimated) {
      return ViewportVisibility(
        useGlobalBounds: true,
        builder: (context, visible) => preview(visible && _candidateForeground),
      );
    }
    return preview(false);
  }

  Widget _sectionTitle(String title, AppColors c) => NavoSectionLabel(
    title: Text(title),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _bottomTabs(AppColors c) {
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.divider, width: 0.5)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          if (widget.allowedTabs.contains(ComposerMediaPickerTab.emoji))
            _tabButton(
              label: AppStrings.t(AppStringKeys.composerPickerEmoji),
              selected: _tab == ComposerMediaPickerTab.emoji,
              onTap: () => _setTab(ComposerMediaPickerTab.emoji),
            ),
          if (widget.allowedTabs.contains(ComposerMediaPickerTab.stickers))
            _tabButton(
              label: AppStrings.t(AppStringKeys.composerPickerStickers),
              selected: _tab == ComposerMediaPickerTab.stickers,
              onTap: () => _setTab(ComposerMediaPickerTab.stickers),
            ),
          if (widget.allowedTabs.contains(ComposerMediaPickerTab.gif))
            _tabButton(
              label: AppStrings.t(AppStringKeys.composerPickerGif),
              selected: _tab == ComposerMediaPickerTab.gif,
              onTap: () => _setTab(ComposerMediaPickerTab.gif),
            ),
        ],
      ),
    );
  }

  Widget _tabButton({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return Expanded(
      child: DesktopClickable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Container(
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? c.searchFill : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Text(
            label,
            style: AppTextStyle.footnote(
              selected ? context.colors.action : c.textSecondary,
              weight: selected ? AppTextWeight.semibold : AppTextWeight.medium,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openTrendingPacks() async {
    try {
      final result = await TdClient.shared.query({
        '@type': 'getTrendingStickerSets',
        'sticker_type': {'@type': 'stickerTypeRegular'},
        'offset': 0,
        'limit': 20,
      });
      final sets = result.objects('sets') ?? const <Map<String, dynamic>>[];
      if (!mounted || sets.isEmpty) return;
      await showGlassSheet<void>(
        context: context,
        scrollMode: OverlayScrollMode.content,
        builder: (ctx) {
          return SafeArea(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: sets.length,
              itemBuilder: (context, i) {
                final info = sets[i];
                final id = info.int64('id') ?? 0;
                final title = info.str('title') ?? '';
                return ListTile(
                  title: Text(title),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(
                      openStickerSetDetail(
                        this.context,
                        id,
                        onSendSticker: (sticker) {
                          if (!mounted) return false;
                          widget.onSendSticker(sticker);
                          return true;
                        },
                      ),
                    );
                  },
                );
              },
            ),
          );
        },
      );
    } catch (_) {}
  }
}
