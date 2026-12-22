import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'custom_emoji.dart';
import 'date_entity_actions.dart';
import 'hashtag_navigation.dart';
import 'inline_emoji_paragraph.dart';
import 'inline_emoji_playback_coordinator.dart';
import 'link_handler.dart';
import 'message_presentation.dart';
import 'message_text_selection.dart';
import 'phone_entity_actions.dart';
import 'package:navo/app/navo_router.dart';

class TelegramRichText extends StatefulWidget {
  const TelegramRichText({
    super.key,
    required this.text,
    this.entities = const [],
    this.style,
    this.linkColor,
    this.underlineLinks = true,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.onBotCommandTap,
    this.quoteBackgroundColor,
    this.chatId,
    this.chatTitle = '',
    this.selectable = false,
    this.onTap,
    this.onSelectionChanged,
    this.onRequestTextSelection,
    this.suppressContextMenu = false,
    this.enableLinkActionsInSelection = false,
    this.selectionOnly = false,
    this.animationsActive = true,
    this.onOpenCustomEmoji,
  });

  final String text;
  final List<MessageTextEntity> entities;
  final TextStyle? style;
  final Color? linkColor;
  final bool underlineLinks;
  final int? maxLines;
  final TextOverflow overflow;
  final ValueChanged<String>? onBotCommandTap;
  final Color? quoteBackgroundColor;
  final int? chatId;
  final String chatTitle;
  final bool selectable;

  /// Optional plain-text action; link spans retain their own recognizers.
  final VoidCallback? onTap;
  final ValueChanged<MessageTextSelection>? onSelectionChanged;

  /// Called on mobile when the user starts selecting text from the normal
  /// browsing state. The chat promotes this to its shared selection mode.
  final VoidCallback? onRequestTextSelection;
  final bool suppressContextMenu;

  /// Keep desktop captions selectable while allowing a normal click on a
  /// link. Mobile selection leaves this off so dragging never opens a link.
  final bool enableLinkActionsInSelection;

  /// Forces one selectable text host even when the message contains block
  /// quote/pre entities. Used by the mobile selection sheet so the platform
  /// toolbar receives one continuous UTF-16 selection range.
  final bool selectionOnly;

  /// Viewport/lifecycle gate for inline TGS custom emoji. Browsing surfaces
  /// default to active; chat rows bind this to their actual visibility.
  final bool animationsActive;
  final ValueChanged<int>? onOpenCustomEmoji;

  @override
  State<TelegramRichText> createState() => _TelegramRichTextState();
}

class _TelegramRichTextState extends State<TelegramRichText> {
  static final _linkRegExp = RegExp(
    r'((?:https?:\/\/|www\.|t\.me\/|telegram\.me\/|tg:\/\/)[^\s]+|(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}(?:\/[^\s]*)?|(?<![\w#])(#[A-Za-z\d_]{2,})|(?<![\w$])(\$[A-Za-z\d_]{2,}))|(?<![\w@])(@[A-Za-z0-9_]{3,32})',
    caseSensitive: false,
  );

  List<GestureRecognizer> _recognizers = <GestureRecognizer>[];
  final List<GestureRecognizer> _retiredRecognizers = <GestureRecognizer>[];
  bool _recognizerDisposalScheduled = false;
  late final String _inlineRegionKey = 'rich:${identityHashCode(this)}';
  Offset? _phoneTapPosition;
  StreamSubscription<int>? _customEmojiResolved;
  Set<int> _observedCustomEmojiIds = const <int>{};
  InlineEmojiPlaybackCoordinator? _emojiPlayback;
  ScrollPosition? _scrollPosition;
  bool _admissionUpdateScheduled = false;
  InlineEmojiPlaybackGrant _lastGrant = const InlineEmojiPlaybackGrant();
  int _animatedEmojiBuildIndex = 0;
  bool _buildingSharedEmojiParagraph = false;
  final List<InlineEmojiPaintOccurrence> _paintOccurrences = [];
  List<Rect> _inlineEmojiRects = const <Rect>[];

  @override
  void initState() {
    super.initState();
    _observeCustomEmojiResolution();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final coordinator = InlineEmojiPlaybackScope.maybeOf(context);
    if (!identical(coordinator, _emojiPlayback)) {
      _emojiPlayback?.removeListener(_onAdmissionChanged);
      _emojiPlayback?.remove(_inlineRegionKey);
      _emojiPlayback = coordinator;
      _emojiPlayback?.addListener(_onAdmissionChanged);
      _lastGrant =
          coordinator?.grantForRegion(_inlineRegionKey) ??
          const InlineEmojiPlaybackGrant();
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (!identical(position, _scrollPosition)) {
      _scrollPosition?.removeListener(_scheduleAdmissionUpdate);
      _scrollPosition = position;
      _scrollPosition?.addListener(_scheduleAdmissionUpdate);
    }
    _scheduleAdmissionUpdate();
  }

  @override
  void didUpdateWidget(TelegramRichText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.entities, widget.entities)) {
      _observeCustomEmojiResolution();
    }
    if (oldWidget.animationsActive != widget.animationsActive ||
        oldWidget.selectable != widget.selectable) {
      _scheduleAdmissionUpdate();
    }
  }

  void _observeCustomEmojiResolution() {
    final ids = widget.entities
        .where((entity) => entity.isCustomEmoji && entity.customEmojiId != null)
        .map((entity) => entity.customEmojiId!)
        .toSet();
    // The shared paragraph deliberately mounts no CustomEmojiView children.
    // Those children used to trigger resolution as a side effect, so the
    // paragraph owner must now request unresolved metadata explicitly.
    for (final id in ids) {
      if (CustomEmojiCenter.shared.get(id) == null) {
        CustomEmojiCenter.shared.request(id);
      }
    }
    if (ids.length == _observedCustomEmojiIds.length &&
        ids.containsAll(_observedCustomEmojiIds)) {
      return;
    }
    _customEmojiResolved?.cancel();
    _customEmojiResolved = null;
    _observedCustomEmojiIds = ids;
    if (ids.isEmpty) return;
    _customEmojiResolved = CustomEmojiCenter.shared.onResolved.listen((id) {
      if (mounted && _observedCustomEmojiIds.contains(id)) {
        _scheduleAdmissionUpdate();
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _customEmojiResolved?.cancel();
    _scrollPosition?.removeListener(_scheduleAdmissionUpdate);
    _emojiPlayback?.removeListener(_onAdmissionChanged);
    _emojiPlayback?.remove(_inlineRegionKey);
    _disposeAllRecognizers();
    super.dispose();
  }

  int get _resolvedAnimatedEmojiCount {
    var count = 0;
    for (final entity in widget.entities) {
      if (!entity.isCustomEmoji || entity.customEmojiId == null) continue;
      final sticker = CustomEmojiCenter.shared.get(entity.customEmojiId!);
      if (sticker != null && (sticker.isTgs || sticker.isWebm)) count++;
    }
    return count;
  }

  InlineEmojiPlaybackGrant get _effectivePlaybackGrant {
    if (!widget.animationsActive || widget.selectable) {
      return const InlineEmojiPlaybackGrant();
    }
    final coordinator = _emojiPlayback;
    if (coordinator != null) {
      return coordinator.grantForRegion(_inlineRegionKey);
    }
    final occurrences = _animatedOccurrenceCandidates;
    final budget = InlineEmojiPlaybackBudget.shared;
    final sources = <InlineEmojiSourceKey>{};
    final indexes = <int>{};
    for (final item in occurrences.indexed) {
      final source = item.$2.source;
      if (!sources.contains(source) &&
          sources.length >= budget.regionSourceLimit) {
        continue;
      }
      if (indexes.length >= budget.regionPlacementLimit) break;
      sources.add(source);
      indexes.add(item.$1);
    }
    return InlineEmojiPlaybackGrant(
      sources: sources,
      occurrenceIndexes: indexes,
    );
  }

  List<InlineEmojiOccurrenceCandidate> get _animatedOccurrenceCandidates {
    final result = <InlineEmojiOccurrenceCandidate>[];
    for (final entity in widget.entities) {
      if (!entity.isCustomEmoji || entity.customEmojiId == null) continue;
      final sticker = CustomEmojiCenter.shared.get(entity.customEmojiId!);
      final file = sticker?.file;
      if (sticker == null ||
          file == null ||
          (!sticker.isTgs && !sticker.isWebm)) {
        continue;
      }
      result.add(
        InlineEmojiOccurrenceCandidate(
          source: InlineEmojiSourceKey(
            accountSlot: TdClient.shared.activeSlot,
            fileId: file.id,
            format: sticker.isTgs
                ? InlineEmojiSourceFormat.tgs
                : InlineEmojiSourceFormat.webm,
            physicalSizeBucket: 32,
            loop: true,
          ),
          distanceToCenter: 0,
        ),
      );
    }
    return result;
  }

  void _onAdmissionChanged() {
    if (!mounted) return;
    final grant = _emojiPlayback!.grantForRegion(_inlineRegionKey);
    if (grant == _lastGrant) return;
    _lastGrant = grant;
    setState(() {});
  }

  void _scheduleAdmissionUpdate() {
    if (_admissionUpdateScheduled || !mounted || _emojiPlayback == null) return;
    _admissionUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _admissionUpdateScheduled = false;
      _updateAdmission();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _updateAdmission() {
    final coordinator = _emojiPlayback;
    if (!mounted || coordinator == null) return;
    final count = _resolvedAnimatedEmojiCount;
    if (!widget.animationsActive ||
        widget.selectable ||
        !TickerMode.valuesOf(context).enabled ||
        count == 0) {
      coordinator.remove(_inlineRegionKey);
      return;
    }
    final box = context.findRenderObject();
    final viewport = _scrollPosition?.context.notificationContext
        ?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) {
      coordinator.remove(_inlineRegionKey);
      return;
    }
    final itemOrigin = box.localToGlobal(Offset.zero);
    final itemRect = itemOrigin & box.size;
    final viewportRect =
        viewport is RenderBox && viewport.attached && viewport.hasSize
        ? viewport.localToGlobal(Offset.zero) & viewport.size
        : Offset.zero & MediaQuery.sizeOf(context);
    if (!itemRect.overlaps(viewportRect)) {
      coordinator.remove(_inlineRegionKey);
      return;
    }
    final viewportCenter = viewportRect.center.dy;
    final rawCandidates = _paintOccurrences.isEmpty
        ? _animatedOccurrenceCandidates
        : [
            for (final (index, occurrence) in _paintOccurrences.indexed)
              if (occurrence.sourceKey case final source?)
                InlineEmojiOccurrenceCandidate(
                  source: source,
                  distanceToCenter: 0,
                  occurrenceIndex: index,
                ),
          ];
    final candidates = <InlineEmojiOccurrenceCandidate>[];
    for (final indexed in rawCandidates.indexed) {
      final occurrenceIndex = indexed.$2.occurrenceIndex ?? indexed.$1;
      if (_paintOccurrences.isNotEmpty &&
          occurrenceIndex >= _inlineEmojiRects.length) {
        continue;
      }
      final localRect = occurrenceIndex < _inlineEmojiRects.length
          ? _inlineEmojiRects[occurrenceIndex]
          : Rect.fromCenter(
              center: box.size.center(Offset.zero),
              width: 1,
              height: 1,
            );
      final globalRect = localRect.shift(itemOrigin);
      if (!globalRect.overlaps(viewportRect)) continue;
      candidates.add(
        InlineEmojiOccurrenceCandidate(
          source: indexed.$2.source,
          distanceToCenter: (globalRect.center.dy - viewportCenter).abs(),
          occurrenceIndex: occurrenceIndex,
        ),
      );
    }
    if (candidates.isEmpty) {
      coordinator.remove(_inlineRegionKey);
      return;
    }
    coordinator.updateRegion(
      _inlineRegionKey,
      occurrences: candidates,
      visible: true,
      distanceToCenter: (itemRect.center.dy - viewportCenter).abs(),
    );
  }

  void _disposeAllRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    for (final recognizer in _retiredRecognizers) {
      recognizer.dispose();
    }
    _retiredRecognizers.clear();
  }

  void _retireRecognizersAfterFrame() {
    if (_recognizers.isEmpty) return;
    _retiredRecognizers.addAll(_recognizers);
    _recognizers = <GestureRecognizer>[];
    if (_recognizerDisposalScheduled) return;
    _recognizerDisposalScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recognizerDisposalScheduled = false;
      for (final recognizer in _retiredRecognizers) {
        recognizer.dispose();
      }
      _retiredRecognizers.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    _animatedEmojiBuildIndex = 0;
    _paintOccurrences.clear();
    _scheduleAdmissionUpdate();
    // The old InlineSpan tree remains reachable until this build is committed.
    // Disposing its recognizers here invalidates an active SelectableText and
    // makes the selection overlay detach/re-attach (and request scrolling).
    _retireRecognizersAfterFrame();
    // RichText and the shared emoji paragraph both bypass Text's inherited
    // font selection. Keep the same family as the surrounding message.
    final inherited = DefaultTextStyle.of(context).style;
    final style = widget.style;
    final baseStyle = style == null
        ? inherited.copyWith(color: context.colors.textPrimary)
        : style.inherit && style.fontFamily == null
        ? style.copyWith(
            fontFamily: inherited.fontFamily,
            fontFamilyFallback:
                style.fontFamilyFallback ?? inherited.fontFamilyFallback,
          )
        : style;
    final linkColor = widget.linkColor ?? context.colors.linkBlue;
    if (widget.selectable &&
        !widget.selectionOnly &&
        widget.maxLines != null &&
        widget.overflow == TextOverflow.ellipsis) {
      // SelectableText.maxLines makes a scrolling editor rather than an
      // ellipsized preview. A selectable paragraph keeps the real line clamp,
      // inline links and mouse selection without changing the source text.
      return SelectionArea(
        onSelectionChanged: (content) {
          final selected = content?.plainText ?? '';
          final start = widget.text.indexOf(selected);
          final unique =
              selected.isNotEmpty &&
              start >= 0 &&
              widget.text.indexOf(selected, start + 1) < 0;
          final selection = unique
              ? messageTextSelection(
                  widget.text,
                  widget.entities,
                  start,
                  start + selected.length,
                )
              : MessageTextSelection(text: selected);
          if (selection.hasText && !isDesktopPlatform) {
            widget.onRequestTextSelection?.call();
          }
          widget.onSelectionChanged?.call(selection);
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: Text.rich(
            TextSpan(
              style: baseStyle,
              children: _spans(context, baseStyle, linkColor),
            ),
            maxLines: widget.maxLines,
            overflow: TextOverflow.ellipsis,
            strutStyle: StrutStyle.disabled,
          ),
        ),
      );
    }
    if (widget.selectable && widget.selectionOnly) {
      return _selectableText(
        TextSpan(
          style: baseStyle,
          children: _spans(context, baseStyle, linkColor),
        ),
      );
    }
    if (widget.selectable && (_hasPreBlock() || _hasBlockQuote())) {
      final structured = _hasPreBlock()
          ? _richTextWithPreBlocks(context, baseStyle, linkColor)
          : _richTextWithQuoteBlocks(context, baseStyle, linkColor);
      // Each structured segment is a selectable rich-text region. Keeping
      // these regions independent avoids a parent SelectionArea competing
      // with the quote/code block's own copy gesture and preserves formatting.
      return structured;
    }
    if (_hasPreBlock()) {
      return _richTextWithPreBlocks(context, baseStyle, linkColor);
    }
    if (_hasBlockQuote()) {
      return _richTextWithQuoteBlocks(context, baseStyle, linkColor);
    }
    if (!widget.selectable &&
        _observedCustomEmojiIds.isNotEmpty &&
        !_hasNonEmojiInlineWidgets()) {
      _buildingSharedEmojiParagraph = true;
      final sharedSpan = TextSpan(
        style: baseStyle,
        children: _spans(context, baseStyle, linkColor),
      );
      _buildingSharedEmojiParagraph = false;
      return InlineEmojiParagraph(
        text: sharedSpan,
        occurrences: List.unmodifiable(_paintOccurrences),
        maxLines: widget.maxLines,
        overflow: widget.overflow,
        onOccurrenceLayout: (rects) {
          if (listEquals(_inlineEmojiRects, rects)) return;
          _inlineEmojiRects = rects;
          _updateAdmission();
        },
        onOpenCustomEmoji: widget.onOpenCustomEmoji,
      );
    }
    final span = TextSpan(
      style: baseStyle,
      children: _spans(context, baseStyle, linkColor),
    );
    if (widget.selectable) {
      return _selectableText(span);
    }
    return RichText(
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textScaler: MediaQuery.textScalerOf(context),
      text: span,
    );
  }

  Widget _selectableText(TextSpan span) {
    return SelectableText.rich(
      span,
      maxLines: widget.maxLines,
      strutStyle: StrutStyle.disabled,
      onTap: widget.onTap,
      onSelectionChanged: (selection, _) {
        if (!selection.isValid || selection.isCollapsed) {
          widget.onSelectionChanged?.call(const MessageTextSelection(text: ''));
          return;
        }
        final selected = messageTextSelection(
          widget.text,
          widget.entities,
          selection.start,
          selection.end,
        );
        if (selected.text.trim().isNotEmpty &&
            !isDesktopPlatform &&
            widget.onRequestTextSelection != null) {
          widget.onRequestTextSelection!.call();
        }
        widget.onSelectionChanged?.call(selected);
      },
      // A null builder deliberately keeps Flutter's native copy/select/share
      // toolbar. The custom builder is only used by browsing surfaces that
      // explicitly suppress selection actions.
      contextMenuBuilder: widget.suppressContextMenu
          ? (context, state) => const SizedBox.shrink()
          : null,
    );
  }

  bool _hasBlockQuote() =>
      _validEntities(widget.text.length).any((entity) => entity.isBlockQuote);

  static bool _isPreEntity(String type) =>
      type == 'textEntityTypePre' || type == 'textEntityTypePreCode';

  bool _hasPreBlock() => _validEntities(
    widget.text.length,
  ).any((entity) => _isPreEntity(entity.type));

  bool _hasNonEmojiInlineWidgets() => _validEntities(widget.text.length).any(
    (entity) =>
        entity.isMathematicalExpression || entity.type == 'textEntityTypeCode',
  );

  /// 官方：pre / precode 是块级等宽代码块，而不是内联胶囊。按实体区间
  /// 把文本切成“内联段落 + 代码块”，代码块带语言标签与复制按钮。
  Widget _richTextWithPreBlocks(
    BuildContext context,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final text = widget.text;
    final entities = _validEntities(text.length);
    final blocks = entities.where((e) => _isPreEntity(e.type)).toList()
      ..sort((a, b) => a.offset.compareTo(b.offset));
    final children = <Widget>[];
    var cursor = 0;
    for (final block in blocks) {
      final start = block.offset.clamp(0, text.length).toInt();
      final end = block.end.clamp(start, text.length).toInt();
      if (end <= cursor) continue;
      if (start > cursor) {
        children.add(
          _richTextSegment(text, cursor, start, entities, baseStyle, linkColor),
        );
      }
      children.add(
        Padding(
          padding: EdgeInsets.only(
            top: children.isEmpty ? 0 : 6,
            bottom: end < text.length ? 6 : 0,
          ),
          child: _preBlockWidget(
            text.substring(start, end),
            block.language,
            baseStyle,
          ),
        ),
      );
      cursor = end;
    }
    if (cursor < text.length) {
      children.add(
        _richTextSegment(
          text,
          cursor,
          text.length,
          entities,
          baseStyle,
          linkColor,
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _preBlockWidget(String code, String? language, TextStyle baseStyle) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.055);
    final fg = baseStyle.color ?? c.textPrimary;
    final lang = (language ?? '').trim();
    final codeStyle = MessagePresentationStyle.code(
      context,
      baseStyle.copyWith(fontSize: (baseStyle.fontSize ?? 14) - 1, height: 1.3),
    );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.small),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (lang.isNotEmpty)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 10, top: 6),
                    child: Text(
                      lang,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MessagePresentationStyle.code(
                        context,
                        AppTextStyle.tiny(fg.withValues(alpha: 0.55)),
                      ),
                    ),
                  ),
                ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _copyMonospaceText(code),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: AppIcon(
                    HeroAppIcons.copy,
                    size: 15,
                    color: fg.withValues(alpha: 0.65),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(10, lang.isEmpty ? 8 : 0, 10, 9),
            child: widget.selectable
                ? SelectableText(
                    code,
                    style: codeStyle,
                    strutStyle: StrutStyle.disabled,
                    onSelectionChanged: (selection, _) {
                      if (!selection.isValid || selection.isCollapsed) {
                        widget.onSelectionChanged?.call(
                          const MessageTextSelection(text: ''),
                        );
                        return;
                      }
                      final selected = messageTextSelection(
                        code,
                        const [],
                        selection.start,
                        selection.end,
                      );
                      if (!isDesktopPlatform &&
                          selected.text.trim().isNotEmpty) {
                        widget.onRequestTextSelection?.call();
                      }
                      widget.onSelectionChanged?.call(selected);
                    },
                    contextMenuBuilder: widget.suppressContextMenu
                        ? (context, state) => const SizedBox.shrink()
                        : null,
                  )
                : Text(code, style: codeStyle),
          ),
        ],
      ),
    );
  }

  Widget _richTextWithQuoteBlocks(
    BuildContext context,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final text = widget.text;
    final entities = _validEntities(text.length);
    final quoteBackground =
        widget.quoteBackgroundColor ?? _defaultQuoteBackground(context);
    final blocks = entities.where((entity) => entity.isBlockQuote).toList()
      ..sort((a, b) => a.offset.compareTo(b.offset));
    final children = <Widget>[];
    var cursor = 0;
    var renderedQuote = false;
    for (final block in blocks) {
      var start = block.offset.clamp(0, text.length).toInt();
      var end = block.end.clamp(start, text.length).toInt();
      if (end <= cursor) continue;

      // TDLib commonly places a separator newline immediately before and
      // after a block quote. It is already represented by the quote padding,
      // so rendering it as ordinary text creates a large blank band.
      var prefixEnd = start;
      while (prefixEnd > cursor &&
          _isLineBreak(text.codeUnitAt(prefixEnd - 1))) {
        prefixEnd--;
      }
      var prefixStart = cursor;
      if (!renderedQuote) {
        while (prefixStart < prefixEnd &&
            _isLineBreak(text.codeUnitAt(prefixStart))) {
          prefixStart++;
        }
      }
      if (prefixEnd > prefixStart) {
        children.add(
          _richTextSegment(
            text,
            prefixStart,
            prefixEnd,
            entities,
            baseStyle,
            linkColor,
          ),
        );
      }

      while (start < end && _isLineBreak(text.codeUnitAt(start))) {
        start++;
      }
      while (end > start && _isLineBreak(text.codeUnitAt(end - 1))) {
        end--;
      }
      if (end <= start) continue;

      var hasFollowingText = false;
      for (var i = end; i < text.length; i++) {
        if (!_isLineBreak(text.codeUnitAt(i))) {
          hasFollowingText = true;
          break;
        }
      }
      children.add(
        Padding(
          padding: EdgeInsets.only(
            top: children.isEmpty ? 0 : 6,
            bottom: hasFollowingText ? 6 : 0,
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(9, 7, 8, 7),
            decoration: BoxDecoration(
              color: quoteBackground,
              borderRadius: BorderRadius.circular(AppRadius.bubble),
              border: Border(
                left: BorderSide(color: context.colors.action, width: 3),
              ),
            ),
            child: _richTextSegment(
              text,
              start,
              end,
              entities.where((entity) => !entity.isBlockQuote).toList(),
              baseStyle,
              linkColor,
            ),
          ),
        ),
      );
      cursor = end;
      renderedQuote = true;
    }
    while (cursor < text.length && _isLineBreak(text.codeUnitAt(cursor))) {
      cursor++;
    }
    if (cursor < text.length) {
      children.add(
        _richTextSegment(
          text,
          cursor,
          text.length,
          entities,
          baseStyle,
          linkColor,
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  /// 未显式指定引用背景时的默认块背景（对齐气泡内引用块的视觉）。
  Color _defaultQuoteBackground(BuildContext context) =>
      context.colors.searchFill.withValues(alpha: 0.65);

  bool _isLineBreak(int codeUnit) => codeUnit == 0x0A || codeUnit == 0x0D;

  Widget _richTextSegment(
    String source,
    int start,
    int end,
    List<MessageTextEntity> sourceEntities,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final text = source.substring(start, end);
    return TelegramRichText(
      text: text,
      entities: _sliceEntities(sourceEntities, start, end),
      style: baseStyle,
      linkColor: linkColor,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      onBotCommandTap: widget.onBotCommandTap,
      chatId: widget.chatId,
      chatTitle: widget.chatTitle,
      selectable: widget.selectable,
      suppressContextMenu: widget.suppressContextMenu,
      enableLinkActionsInSelection: widget.enableLinkActionsInSelection,
      onRequestTextSelection: widget.onRequestTextSelection,
      onTap: widget.onTap,
      animationsActive: widget.animationsActive,
      onOpenCustomEmoji: widget.onOpenCustomEmoji,
    );
  }

  List<MessageTextEntity> _sliceEntities(
    List<MessageTextEntity> source,
    int start,
    int end,
  ) {
    final sliced = <MessageTextEntity>[];
    for (final entity in source) {
      if (entity.end <= start || entity.offset >= end || entity.isBlockQuote) {
        continue;
      }
      final nextStart = entity.offset.clamp(start, end).toInt();
      final nextEnd = entity.end.clamp(nextStart, end).toInt();
      if (nextEnd <= nextStart) continue;
      sliced.add(
        MessageTextEntity(
          offset: nextStart - start,
          length: nextEnd - nextStart,
          type: entity.type,
          url: entity.url,
          userId: entity.userId,
          customEmojiId: entity.customEmojiId,
          language: entity.language,
        ),
      );
    }
    return sliced;
  }

  List<InlineSpan> _spans(
    BuildContext context,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final text = widget.text;
    if (text.isEmpty) return const [];
    final entities = _validEntities(text.length);
    if (entities.isEmpty) {
      return _autoLinkSpans(context, text, baseStyle, linkColor);
    }

    final cuts = <int>{0, text.length};
    for (final entity in entities) {
      cuts.add(entity.offset);
      cuts.add(entity.end);
    }
    final orderedCuts = cuts.toList()..sort();
    final spans = <InlineSpan>[];
    for (var i = 0; i < orderedCuts.length - 1; i++) {
      final start = orderedCuts[i];
      final end = orderedCuts[i + 1];
      if (start >= end) continue;
      final segment = text.substring(start, end);
      final active = entities
          .where((entity) => entity.offset < end && entity.end > start)
          .toList(growable: false);
      spans.addAll(
        _entitySpans(context, segment, active, baseStyle, linkColor),
      );
    }
    return spans;
  }

  List<MessageTextEntity> _validEntities(int textLength) {
    return widget.entities
        .where(
          (entity) =>
              entity.length > 0 &&
              entity.offset >= 0 &&
              entity.offset < textLength &&
              entity.end <= textLength,
        )
        .toList()
      ..sort((a, b) {
        final start = a.offset.compareTo(b.offset);
        return start != 0 ? start : b.length.compareTo(a.length);
      });
  }

  List<InlineSpan> _entitySpans(
    BuildContext context,
    String segment,
    List<MessageTextEntity> active,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final style = _entityStyle(active, baseStyle, linkColor);
    final customEmojiId = _customEmojiId(active);
    if (customEmojiId != null) {
      if (widget.selectable) {
        return [TextSpan(text: segment, style: style)];
      }
      final sticker = CustomEmojiCenter.shared.get(customEmojiId);
      final emojiSize = (style.fontSize ?? baseStyle.fontSize ?? 16) * 1.25;
      final animated = sticker != null && (sticker.isTgs || sticker.isWebm);
      final occurrenceIndex =
          _buildingSharedEmojiParagraph && _emojiPlayback != null
          ? _paintOccurrences.length
          : _animatedEmojiBuildIndex;
      final sourceFile = sticker?.file;
      final requestedPixels =
          (emojiSize * MediaQuery.devicePixelRatioOf(context)).round();
      const buckets = [16, 20, 24, 32, 40, 48, 64];
      final physicalBucket = buckets.firstWhere(
        (bucket) => requestedPixels <= bucket,
        orElse: () => buckets.last,
      );
      final sourceKey = animated && sourceFile != null
          ? InlineEmojiSourceKey(
              accountSlot: TdClient.shared.activeSlot,
              fileId: sourceFile.id,
              format: sticker.isTgs
                  ? InlineEmojiSourceFormat.tgs
                  : InlineEmojiSourceFormat.webm,
              physicalSizeBucket: physicalBucket,
              loop: true,
            )
          : null;
      final animate =
          animated && _effectivePlaybackGrant.allowsOccurrence(occurrenceIndex);
      if (animated) _animatedEmojiBuildIndex++;
      if (_buildingSharedEmojiParagraph) {
        final paintThumbnail =
            sticker?.thumb ?? (!animated ? sticker?.file : null);
        _paintOccurrences.add(
          InlineEmojiPaintOccurrence(
            customEmojiId: customEmojiId,
            size: emojiSize,
            thumbnail: paintThumbnail,
            fallbackText: segment,
            fallbackStyle: style,
            animatedFile: sourceFile,
            sourceKey: sourceKey,
            admitted: animate,
            color: sticker?.needsRepainting == true ? style.color : null,
          ),
        );
        // The render paragraph supplies exact placeholder dimensions.
        // Its span must not depend on thumbnail or playback admission.
        return const [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SizedBox.shrink(),
          ),
        ];
      }
      return [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onOpenCustomEmoji == null
                ? null
                : () => widget.onOpenCustomEmoji!(customEmojiId),
            child: CustomEmojiView(
              id: customEmojiId,
              size: emojiSize,
              color: style.color,
              loop: false,
              active: animate,
              lazyLoad: true,
              static: animated && !animate,
              inline: true,
            ),
          ),
        ),
      ];
    }
    if (_hasMath(active)) {
      return [
        widget.selectable
            ? TextSpan(text: segment, style: style)
            : _mathSpan(segment, style),
      ];
    }
    if (_hasCode(active)) {
      return [
        widget.selectable
            ? TextSpan(text: segment, style: style)
            : _codeSpan(segment, style),
      ];
    }

    final mentionUserId = _mentionUserId(active);
    if (mentionUserId != null) {
      if (widget.selectable && !widget.enableLinkActionsInSelection) {
        return [TextSpan(text: segment, style: style)];
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          NavoRouter.openUserProfile(
            context,
            userId: mentionUserId,
            name: segment,
          );
        };
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }

    if (_hasHashtagEntity(active)) {
      if (widget.selectable && !widget.enableLinkActionsInSelection) {
        return [TextSpan(text: segment, style: style)];
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => openHashtagSearch(
          context,
          rawTag: segment,
          chatId: widget.chatId,
          chatTitle: widget.chatTitle,
        );
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }

    final dateUnix = _dateUnix(active);
    if (dateUnix != null) {
      if (widget.selectable && !widget.enableLinkActionsInSelection) {
        return [TextSpan(text: segment, style: style)];
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => showDateEntityActions(
          context,
          DateTime.fromMillisecondsSinceEpoch(dateUnix * 1000),
          title: segment,
        );
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }

    if (_hasPhone(active)) {
      if (widget.selectable && !widget.enableLinkActionsInSelection) {
        return [TextSpan(text: segment, style: style)];
      }
      if (widget.selectable) {
        final recognizer = TapGestureRecognizer()
          ..onTap = () => showPhoneNumberActions(context, segment);
        _recognizers.add(recognizer);
        return [TextSpan(text: segment, style: style, recognizer: recognizer)];
      }
      return [
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _phoneTapPosition = d.globalPosition,
            onTap: () => showPhoneNumberActions(
              context,
              segment,
              anchor: _phoneTapPosition,
            ),
            child: Text(segment, style: style),
          ),
        ),
      ];
    }

    final target = _entityTapTarget(segment, active);
    if (target == '__bot_command__') {
      if (widget.selectable && !widget.enableLinkActionsInSelection) {
        return [TextSpan(text: segment, style: style)];
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.onBotCommandTap?.call(segment.trim());
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }
    if (target != null) {
      if (widget.selectable && !widget.enableLinkActionsInSelection) {
        return [TextSpan(text: segment, style: style)];
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => openLink(context, target);
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }

    return _autoLinkSpans(context, segment, style, linkColor);
  }

  InlineSpan _codeSpan(String segment, TextStyle style) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _copyMonospaceText(segment),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            constraints: const BoxConstraints(minWidth: 30, minHeight: 24),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: _codeBackgroundColor,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(segment, style: style),
          ),
        ),
      ),
    );
  }

  InlineSpan _mathSpan(String segment, TextStyle style) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: _LatexInline(expression: segment, style: style),
    );
  }

  Color get _codeBackgroundColor {
    return (Theme.of(context).brightness == Brightness.dark
            ? Colors.white
            : Colors.black)
        .withValues(alpha: 0.10);
  }

  void _copyMonospaceText(String text) {
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    showToast(context, AppStringKeys.topicPostContentCopied);
  }

  TextStyle _entityStyle(
    List<MessageTextEntity> active,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    var style = baseStyle;
    final decorations = <TextDecoration>[];
    var fontFeatures = const <FontFeature>[];
    for (final entity in active) {
      switch (entity.type) {
        case 'textEntityTypeBold':
          style = style.copyWith(fontWeight: FontWeight.w700);
        case 'textEntityTypeItalic':
          style = style.copyWith(fontStyle: FontStyle.italic);
        case 'textEntityTypeUnderline':
          decorations.add(TextDecoration.underline);
        case 'textEntityTypeStrikethrough':
          decorations.add(TextDecoration.lineThrough);
        case 'textEntityTypeCode':
        case 'textEntityTypePre':
        case 'textEntityTypePreCode':
          style = MessagePresentationStyle.code(context, style);
        case 'textEntityTypeSpoiler':
          final color = style.color ?? Colors.black;
          style = style.copyWith(
            color: color.withValues(alpha: 0.08),
            backgroundColor: color.withValues(alpha: 0.28),
          );
        case 'textEntityTypeMarked':
          style = style.copyWith(
            backgroundColor: Colors.amber.withValues(alpha: 0.32),
          );
        case 'textEntityTypeSubscript':
          fontFeatures = const [FontFeature.subscripts()];
        case 'textEntityTypeSuperscript':
          fontFeatures = const [FontFeature.superscripts()];
        case 'textEntityTypeTextUrl':
        case 'textEntityTypeUrl':
        case 'textEntityTypeMention':
        case 'textEntityTypeMentionName':
        case 'textEntityTypeHashtag':
        case 'textEntityTypeCashtag':
        case 'textEntityTypeBotCommand':
        case 'textEntityTypeEmailAddress':
        case 'textEntityTypePhoneNumber':
        case 'textEntityTypeBankCardNumber':
        case 'textEntityTypeMediaTimestamp':
        case 'textEntityTypeDateTime':
          style = style.copyWith(
            color: linkColor,
            decoration: widget.underlineLinks
                ? TextDecoration.underline
                : TextDecoration.none,
            decorationColor: linkColor,
          );
      }
    }
    if (decorations.isNotEmpty) {
      style = style.copyWith(
        decoration: TextDecoration.combine(decorations),
        decorationColor: style.color,
      );
    }
    if (fontFeatures.isNotEmpty) {
      style = style.copyWith(fontFeatures: fontFeatures);
    }
    return style;
  }

  int? _customEmojiId(List<MessageTextEntity> active) {
    for (final entity in active.reversed) {
      if (entity.isCustomEmoji && entity.customEmojiId != null) {
        return entity.customEmojiId;
      }
    }
    return null;
  }

  bool _hasCode(List<MessageTextEntity> active) {
    return active.any(
      (entity) =>
          entity.type == 'textEntityTypeCode' ||
          entity.type == 'textEntityTypePre' ||
          entity.type == 'textEntityTypePreCode',
    );
  }

  bool _hasMath(List<MessageTextEntity> active) {
    return active.any((entity) => entity.isMathematicalExpression);
  }

  bool _hasHashtagEntity(List<MessageTextEntity> active) {
    return active.any((entity) => isHashtagEntityType(entity.type));
  }

  bool _hasPhone(List<MessageTextEntity> active) {
    return active.any((entity) => entity.type == 'textEntityTypePhoneNumber');
  }

  int? _dateUnix(List<MessageTextEntity> active) {
    for (final entity in active.reversed) {
      if (entity.isDateTime && (entity.unixTime ?? 0) > 0) {
        return entity.unixTime;
      }
    }
    return null;
  }

  int? _mentionUserId(List<MessageTextEntity> active) {
    for (final entity in active.reversed) {
      if (entity.type == 'textEntityTypeMentionName' && entity.userId != null) {
        return entity.userId;
      }
    }
    return null;
  }

  String? _entityTapTarget(String segment, List<MessageTextEntity> active) {
    for (final entity in active.reversed) {
      switch (entity.type) {
        case 'textEntityTypeTextUrl':
          return entity.url;
        case 'textEntityTypeUrl':
          return widget.text.substring(entity.offset, entity.end);
        case 'textEntityTypeMention':
          final mention = widget.text.substring(entity.offset, entity.end);
          return mention.startsWith('@') ? mention : null;
        case 'textEntityTypeBotCommand':
          return '__bot_command__';
        case 'textEntityTypeEmailAddress':
          return 'mailto:$segment';
        case 'textEntityTypePhoneNumber':
          return 'tel:${segment.replaceAll(RegExp(r'[^0-9+]'), '')}';
      }
    }
    return null;
  }

  List<InlineSpan> _autoLinkSpans(
    BuildContext context,
    String text,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final match in _linkRegExp.allMatches(text)) {
      if (match.start > last) {
        spans.add(TextSpan(text: text.substring(last, match.start)));
      }
      final matched = text.substring(match.start, match.end);
      // Capturing groups: (1)=url/domain/tag branch, (2)=#hashtag, (3)=$cashtag,
      // (4)=@mention. Prefer prefix checks so indices can't drift.
      final isMention = matched.startsWith('@');
      final isHashtag =
          !isMention &&
          (matched.startsWith('#') || matched.startsWith(r'$')) &&
          normalizeHashtag(matched) != null;
      if (widget.selectable && !widget.enableLinkActionsInSelection) {
        spans.add(
          TextSpan(
            text: matched,
            style: baseStyle.copyWith(
              color: linkColor,
              decoration: isMention
                  ? baseStyle.decoration
                  : widget.underlineLinks
                  ? TextDecoration.underline
                  : TextDecoration.none,
              decorationColor: linkColor,
            ),
          ),
        );
        last = match.end;
        continue;
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          if (isHashtag) {
            openHashtagSearch(
              context,
              rawTag: matched,
              chatId: widget.chatId,
              chatTitle: widget.chatTitle,
            );
            return;
          }
          openLink(context, matched);
        };
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: matched,
          style: baseStyle.copyWith(
            color: linkColor,
            decoration: isMention
                ? baseStyle.decoration
                : widget.underlineLinks
                ? TextDecoration.underline
                : TextDecoration.none,
            decorationColor: linkColor,
          ),
          recognizer: recognizer,
        ),
      );
      last = match.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return spans;
  }
}

class _LatexInline extends StatelessWidget {
  const _LatexInline({required this.expression, required this.style});

  final String expression;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    try {
      return Math.tex(
        expression,
        textStyle: style,
        mathStyle: MathStyle.text,
        onErrorFallback: (error) => Text(expression, style: style),
      );
    } catch (_) {
      return Text(expression, style: style);
    }
  }
}
