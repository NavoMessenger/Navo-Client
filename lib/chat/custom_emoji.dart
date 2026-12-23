//
//  custom_emoji.dart
//
//  Telegram custom (premium) emoji: a batching resolver that turns
//  custom_emoji_ids into their sticker files (getCustomEmojiStickers), and an
//  inline widget that renders one at text size — animated (.tgs/Lottie) or
//  static (webp). Also a shared sticker-array parser (port of the Swift
//  `StickerStore.parse`) used by the sticker + emoji stores.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart' show FrameRate;

import '../app/bounded_lru_map.dart';
import '../components/photo_avatar.dart';
import '../components/viewport_visibility.dart';
import '../media/animation_playback_scheduler.dart';
import '../media/media_session_coordinator.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import 'animated_sticker_view.dart';
import 'sticker_item.dart';
import 'video_sticker_view.dart';

/// Parses a TDLib `stickers` array into pickable items (regular or custom
/// emoji). Captures `custom_emoji_id` + animated flag + display thumbnail.
List<StickerItem> parseStickers(List<Map<String, dynamic>>? array) {
  if (array == null) return [];
  final out = <StickerItem>[];
  for (final sticker in array) {
    final file = sticker.obj('sticker');
    // File ids are int53/int64 — accept both numeric and string forms.
    final id = file?.int64('id') ?? file?.integer('id');
    if (file == null || id == null) continue;
    final fileRef = TDParse.fileRef(file) ?? TdFileRef(id: id);
    final format = sticker.obj('format')?.type;
    final isAnimated = format == 'stickerFormatTgs';
    final isVideo = format == 'stickerFormatWebm';
    final thumb =
        TDParse.fileRef(sticker.obj('thumbnail')?.obj('file')) ??
        (isVideo || isAnimated ? null : fileRef);
    out.add(
      StickerItem(
        id: id,
        file: fileRef,
        remoteId: file.obj('remote')?.str('id'),
        width: sticker.integer('width') ?? 512,
        height: sticker.integer('height') ?? 512,
        emoji: sticker.str('emoji') ?? '',
        isAnimated: isAnimated,
        isVideo: isVideo,
        thumb: thumb,
        customEmojiId: sticker.obj('full_type')?.int64('custom_emoji_id') ?? 0,
      ),
    );
  }
  return out;
}

class CustomEmojiSticker {
  CustomEmojiSticker({
    this.file,
    this.thumb,
    this.setId = 0,
    this.isTgs = false,
    this.isWebm = false,
    this.needsRepainting = false,
  });
  final TdFileRef? file;
  final TdFileRef? thumb;
  final int setId;
  final bool isTgs; // Lottie (animate)
  final bool isWebm; // video — render its static thumbnail, not the file
  final bool needsRepainting; // monochrome — tint to the surrounding text color
}

/// Resolves custom_emoji_ids → sticker files, batched + cached, so many inline
/// emoji in a transcript resolve in a few TDLib calls.
class CustomEmojiCenter {
  CustomEmojiCenter._();
  static final CustomEmojiCenter shared = CustomEmojiCenter._();

  static const int _maxCachedStickers = 4096;
  final BoundedLruMap<int, CustomEmojiSticker> _cache =
      BoundedLruMap<int, CustomEmojiSticker>(maximumSize: _maxCachedStickers);
  final Set<int> _pending = {};
  bool _scheduled = false;
  final Set<int> _inFlight = {};
  int _generation = 0;
  final StreamController<int> _resolved = StreamController.broadcast();

  Stream<int> get onResolved => _resolved.stream;
  CustomEmojiSticker? get(int id) => _cache[id];

  /// Privacy-safe cache/request counts for process health diagnostics.
  int get cachedStickerCount => _cache.length;
  int get pendingStickerCount => _pending.length;

  @visibleForTesting
  void seedForTesting(int id, CustomEmojiSticker sticker) {
    _cache[id] = sticker;
  }

  void trimForMemoryPressure() => _cache.trimTo(_maxCachedStickers ~/ 4);

  /// Invalidates batched lookups started before a system wake. Existing
  /// callers will time out or retry against the current account generation.
  void resetPendingForRecovery() {
    _generation++;
    _inFlight.clear();
    _pending.clear();
    _scheduled = false;
  }

  /// Ensures [id] is resolved and returns its sticker pack id when known.
  Future<int?> resolveSetId(int id) async {
    if (id == 0) return null;
    final cached = _cache[id];
    if (cached != null) {
      return cached.setId == 0 ? null : cached.setId;
    }
    request(id);
    try {
      await onResolved
          .firstWhere((rid) => rid == id)
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      return null;
    }
    final setId = _cache[id]?.setId ?? 0;
    return setId == 0 ? null : setId;
  }

  void reset() {
    _generation += 1;
    _inFlight.clear();
    _cache.clear();
    _pending.clear();
    _scheduled = false;
  }

  void request(int id) {
    if (id == 0 ||
        _cache.containsKey(id) ||
        _inFlight.contains(id) ||
        !_pending.add(id))
      return;
    if (_scheduled) return;
    _scheduled = true;
    final generation = _generation;
    scheduleMicrotask(() {
      if (generation == _generation) unawaited(_flush(generation));
    });
  }

  Future<void> _flush(int generation) async {
    _scheduled = false;
    final ids = _pending.toList();
    _pending.clear();
    _inFlight.addAll(ids);
    try {
      for (var i = 0; i < ids.length && generation == _generation; i += 200) {
        final batch = ids.sublist(i, math.min(i + 200, ids.length));
        await _resolveBatch(batch, generation);
      }
    } finally {
      if (generation == _generation) _inFlight.removeAll(ids);
    }
  }

  // TDLib rejects an entire batch containing an invalid id. Split just the
  // rejected batch, keeping valid ids batched instead of retrying serially.
  Future<void> _resolveBatch(
    List<int> batch,
    int generation, {
    bool retry = true,
  }) async {
    if (generation != _generation) return;
    try {
      final result = await _queryStickers(batch);
      if (generation == _generation) _ingest(result, generation);
    } on TdError catch (error) {
      if (error.code == 400 && batch.length > 1) {
        final middle = batch.length ~/ 2;
        await _resolveBatch(batch.sublist(0, middle), generation);
        await _resolveBatch(batch.sublist(middle), generation);
      } else if (retry && error.code >= 500) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await _resolveBatch(batch, generation, retry: false);
      } else if (kDebugMode) {
        debugPrint('[emoji-center] sticker lookup failed: ${error.code}');
      }
    } on TimeoutException {
      if (retry) await _resolveBatch(batch, generation, retry: false);
    } catch (_) {
      if (kDebugMode) debugPrint('[emoji-center] sticker lookup interrupted');
    }
  }

  Future<Map<String, dynamic>> _queryStickers(List<int> batch) {
    return TdClient.shared.query({
      '@type': 'getCustomEmojiStickers',
      'custom_emoji_ids': batch.map((e) => e.toString()).toList(),
    });
  }

  void _ingest(Map<String, dynamic> res, int generation) {
    final stickers = res.objects('stickers') ?? const <Map<String, dynamic>>[];
    for (final s in stickers) {
      final cid = s.obj('full_type')?.int64('custom_emoji_id');
      if (cid == null) continue;
      final format = s.obj('format')?.type;
      _cache[cid] = CustomEmojiSticker(
        file: TDParse.fileRef(s.obj('sticker')),
        thumb: TDParse.fileRef(s.obj('thumbnail')?.obj('file')),
        setId: s.int64('set_id') ?? 0,
        isTgs: format == 'stickerFormatTgs',
        isWebm: format == 'stickerFormatWebm',
        needsRepainting:
            s.obj('full_type')?.boolean('needs_repainting') ?? false,
      );
      _resolved.add(cid);
    }
  }
}

/// Inline rendering of a single custom emoji at [size] (defaults to text size).
class CustomEmojiView extends StatefulWidget {
  const CustomEmojiView({
    super.key,
    required this.id,
    this.size = 20,
    this.color,
    this.forceAnimate = false,
    this.loop = true,
    this.playbackMode,
    this.active = true,
    this.lazyLoad = false,
    this.static = false,
    this.gift = false,
    this.inline = false,
  });
  final int id;
  final double size;
  final Color? color; // tint for monochrome (needs_repainting) emoji

  /// When true, animate even below the usual size threshold (status badges).
  final bool forceAnimate;

  /// When false the emoji animation plays once and stops at the final frame.
  final bool loop;
  final AnimationPlaybackMode? playbackMode;

  /// When false the animation is paused / decoder released (visibility
  /// gating in grids); defaults keep existing behavior.
  final bool active;

  /// When true and [active] is false, decoding is deferred until visible
  /// (gift-list gating); chat usages keep the default false.
  final bool lazyLoad;

  /// When true renders the static thumbnail only — no animation decode or
  /// playback (gift lists). Defaults keep existing behavior.
  final bool static;

  /// Uses the gift-specific native cache category while retaining custom
  /// emoji metadata resolution and tint behavior.
  final bool gift;

  /// Enables the compact, staggered transcript rendering path. This is kept
  /// separate from status badges and gift surfaces, which may need larger
  /// textures or immediate playback.
  final bool inline;

  @override
  State<CustomEmojiView> createState() => _CustomEmojiViewState();
}

class _CustomEmojiViewState extends State<CustomEmojiView> {
  StreamSubscription<int>? _sub;

  AnimationPlaybackMode get _mode => widget.static
      ? AnimationPlaybackMode.static
      : widget.playbackMode ??
            (widget.loop
                ? AnimationPlaybackMode.loop
                : AnimationPlaybackMode.oncePerVisibility);

  @override
  void initState() {
    super.initState();
    _syncRequest();
  }

  @override
  void didUpdateWidget(covariant CustomEmojiView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _syncRequest();
  }

  void _syncRequest() {
    _sub?.cancel();
    _sub = null;
    final center = CustomEmojiCenter.shared;
    if (center.get(widget.id) == null) {
      center.request(widget.id);
      _sub = center.onResolved.listen((rid) {
        if (rid != widget.id) return;
        // One-shot: once resolved the cache serves every later build, so stop
        // paying for broadcast fan-out in long transcripts.
        _sub?.cancel();
        _sub = null;
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reserve the same space for an unresolved emoji, its thumbnail, and
    // playback. An inline thumbnail's native width must not reflow the text.
    return SizedBox.square(
      dimension: widget.size,
      child: ViewportVisibility(
        // Cached rows and nested lists can be mounted without being visible.
        useGlobalBounds: true,
        builder: _buildEmoji,
      ),
    );
  }

  Widget _buildEmoji(BuildContext context, bool visible) {
    final s = CustomEmojiCenter.shared.get(widget.id);
    if (s == null) return const SizedBox.shrink();
    final animationsActive =
        widget.active && visible && TickerMode.valuesOf(context).enabled;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = math.max(1, (widget.size * dpr).round());
    if (_mode.isStatic) {
      final thumb = s.thumb;
      if (thumb == null) {
        return const SizedBox.shrink();
      }
      return TDImage(
        photo: thumb,
        loadIntent: MediaImageLoadIntent.thumbnail,
        cornerRadius: 0,
        fit: BoxFit.contain,
        cacheWidth: cachePx,
        cacheHeight: cachePx,
      );
    }
    // tgs → Lottie (or static thumb at text size). webm → video / thumb.
    // webp/other → the sticker file (falls back to thumb).
    Widget child;
    if (s.isTgs && s.file != null) {
      final thumb = s.thumb;
      if (!animationsActive && thumb != null) {
        child = TDImage(
          photo: thumb,
          loadIntent: MediaImageLoadIntent.thumbnail,
          cornerRadius: 0,
          fit: BoxFit.contain,
          cacheWidth: cachePx,
          cacheHeight: cachePx,
        );
      } else {
        // Pure-Dart Lottie shares parsed compositions and the process clock.
        // Visibility and the playback scheduler bound independent glyphs.
        child = AnimatedStickerView(
          file: s.file!,
          frameRate: const FrameRate(30),
          loop: _mode.isLoop,
          playbackMode: _mode,
          active: animationsActive,
          // Chat rows are viewport-gated; never inflate an offscreen custom
          // emoji merely because its ListView cache child was built.
          lazyLoad: true,
          playbackKind: AnimationPlaybackKind.customEmojiTgs,
          physicalSize: cachePx,
          gift: widget.gift,
          inlineEmoji: widget.inline,
        );
        // Keep the static thumbnail underneath while the Lottie is loading or
        // failed — a worn-gift model animation is complex and can paint-fail;
        // without this the badge stays blank (official always shows something).
        if (thumb != null) {
          child = Stack(
            fit: StackFit.expand,
            children: [
              TDImage(
                photo: thumb,
                loadIntent: MediaImageLoadIntent.thumbnail,
                cornerRadius: 0,
                fit: BoxFit.contain,
                cacheWidth: cachePx,
                cacheHeight: cachePx,
              ),
              child,
            ],
          );
        }
      }
    } else if (s.isWebm && s.file != null) {
      // Every platform now uses the same video-sticker player and its global
      // decoder budget. The old mobile-only thumbnail fallback made all WebM
      // custom emoji look frozen on iOS/Android. Keep only tiny status glyphs
      // static: their animation is imperceptible, while a chat message's
      // 20px+ emoji participates in the bounded playback queue.
      final shouldAnimate = widget.forceAnimate || widget.size >= 20;
      if (!shouldAnimate) {
        final img = s.thumb ?? s.file;
        child = img == null
            ? const SizedBox.shrink()
            : TDImage(
                photo: img,
                cornerRadius: 0,
                fit: BoxFit.contain,
                cacheWidth: cachePx,
                cacheHeight: cachePx,
              );
      } else {
        child = VideoStickerView(
          file: s.file!,
          fallback: s.thumb,
          owner: MediaSessionOwner.decorative,
          loop: _mode.isLoop,
          playbackMode: _mode,
          active: animationsActive,
        );
      }
    } else {
      final img = s.file ?? s.thumb;
      if (img == null) return const SizedBox.shrink();
      child = TDImage(
        photo: img,
        cornerRadius: 0,
        fit: BoxFit.contain,
        cacheWidth: cachePx,
        cacheHeight: cachePx,
      );
    }
    // Monochrome (needs_repainting) emoji are white glyphs — tint to the
    // surrounding text color so they're visible on light bubbles.
    if (s.needsRepainting && widget.color != null) {
      child = ColorFiltered(
        colorFilter: ColorFilter.mode(widget.color!, BlendMode.srcATop),
        child: child,
      );
    }
    return child;
  }
}
