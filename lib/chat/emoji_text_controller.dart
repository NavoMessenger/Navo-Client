//
//  emoji_text_controller.dart
//
//  A TextEditingController that supports inline Telegram custom (premium) emoji
//  inside the composer. Each inserted custom emoji is stored as a private-use
//  placeholder code unit (U+E000+); buildTextSpan renders those as inline
//  animated emoji, and toFormatted() converts the field to TDLib formattedText
//  (replacing each placeholder with its fallback emoji + a
//  textEntityTypeCustomEmoji entity at the correct UTF-16 offset).
//

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'custom_emoji.dart';
import 'message_presentation.dart';

/// Clamps selection / composing into `text` bounds.
///
/// Platform IMEs (especially macOS CJK) can briefly report caret offsets past
/// `text.length`, which trips Flutter's debug asserts in
/// `TextEditingValue.fromJSON` / `TextEditingController`.
TextEditingValue sanitizeTextEditingValue(TextEditingValue value) {
  final len = value.text.length;
  var selection = value.selection;
  var composing = value.composing;

  if (selection.baseOffset >= 0 || selection.extentOffset >= 0) {
    final base = selection.baseOffset < 0
        ? selection.baseOffset
        : selection.baseOffset.clamp(0, len);
    final extent = selection.extentOffset < 0
        ? selection.extentOffset
        : selection.extentOffset.clamp(0, len);
    if (base != selection.baseOffset || extent != selection.extentOffset) {
      selection = selection.copyWith(baseOffset: base, extentOffset: extent);
    }
  }

  if (composing.isValid) {
    final start = composing.start.clamp(0, len);
    final end = composing.end.clamp(0, len);
    if (start > end) {
      composing = TextRange.empty;
    } else if (start != composing.start || end != composing.end) {
      composing = TextRange(start: start, end: end);
    }
  }

  if (identical(selection, value.selection) &&
      identical(composing, value.composing)) {
    return value;
  }
  return value.copyWith(selection: selection, composing: composing);
}

/// Shared guard for programmatic edits and submit actions across composers.
bool hasActiveComposition(TextEditingController controller) =>
    controller.value.isComposingRangeValid &&
    !controller.value.composing.isCollapsed;

typedef _Emoji = ({int id, String fallback});

class _ComposerTextEntity {
  _ComposerTextEntity({
    required this.offset,
    required this.length,
    required this.type,
    this.url,
    this.unixTime,
    this.formattingType,
    this.preserveDateText = false,
  });

  int offset;
  int length;
  final String type;
  final String? url;
  final int? unixTime;
  final Map<String, dynamic>? formattingType;
  final bool preserveDateText;

  int get end => offset + length;

  _ComposerTextEntity copyWith({int? offset, int? length}) {
    return _ComposerTextEntity(
      offset: offset ?? this.offset,
      length: length ?? this.length,
      type: type,
      url: url,
      unixTime: unixTime,
      formattingType: formattingType,
      preserveDateText: preserveDateText,
    );
  }

  Map<String, dynamic> toTdJson(int offset, int length) {
    final typeJson = <String, dynamic>{'@type': type};
    if (type == 'textEntityTypeTextUrl' && (url ?? '').isNotEmpty) {
      typeJson['url'] = url;
    }
    if (type == 'textEntityTypeDateTime') {
      typeJson['unix_time'] = unixTime ?? 0;
      // A null formatting_type is meaningful in TDLib: keep the selected
      // source text exactly as written. Supplying an absolute format here
      // asks Telegram clients to replace even an arbitrary label with their
      // localized date rendering.
      if (!preserveDateText) {
        typeJson['formatting_type'] =
            formattingType ??
            const {
              '@type': 'dateTimeFormattingTypeAbsolute',
              'time_precision': {'@type': 'dateTimePartPrecisionNone'},
              'date_precision': {'@type': 'dateTimePartPrecisionLong'},
              'show_day_of_week': false,
            };
      }
    }
    return {
      '@type': 'textEntity',
      'offset': offset,
      'length': length,
      'type': typeJson,
    };
  }
}

class EmojiTextEditingController extends TextEditingController {
  final Map<int, _Emoji> _byCode = {}; // PUA code unit -> emoji
  final Map<int, int> _codeForId = {}; // custom_emoji_id -> PUA code unit
  final List<_ComposerTextEntity> _entities = [];
  int _next = 0xE000; // BMP Private Use Area (single UTF-16 unit each)
  String _lastText = '';
  int _editRevision = 0;
  int get editRevision => _editRevision;

  @override
  set value(TextEditingValue newValue) {
    // macOS / CJK IMEs occasionally report selection or composing offsets past
    // text.length. Clamp before Flutter asserts or EditableText throws.
    newValue = sanitizeTextEditingValue(newValue);
    _applyEdit(_lastText, newValue.text);
    _lastText = newValue.text;
    super.value = newValue;
  }

  @override
  void clear() {
    _entities.clear();
    _byCode.clear();
    _codeForId.clear();
    _next = 0xE000;
    _lastText = '';
    super.clear();
  }

  /// Restores a formatted message into the composer: replaces custom-emoji
  /// fallback spans with PUA placeholders (mirroring [insertCustomEmoji]) and
  /// rebuilds the entity list from TDLib text-entity JSON. Used when starting
  /// an inline edit so bold/italic/links/code come back into the editor.
  void loadFormattedText(
    String rawText,
    List<Map<String, dynamic>> tdEntities,
  ) {
    _entities.clear();
    _byCode.clear();
    _codeForId.clear();
    _next = 0xE000;

    final customs = <({int offset, int length, int id, String fallback})>[];
    final plain = <Map<String, dynamic>>[];
    for (final e in tdEntities) {
      final type = (e['type'] is Map)
          ? (e['type'] as Map)['@type'] as String?
          : null;
      if (type == 'textEntityTypeCustomEmoji') {
        final offset = (e['offset'] as num?)?.toInt() ?? 0;
        final length = (e['length'] as num?)?.toInt() ?? 0;
        final id = int.tryParse('${e['custom_emoji_id'] ?? ''}') ?? 0;
        if (offset >= 0 &&
            length > 0 &&
            id > 0 &&
            offset + length <= rawText.length) {
          customs.add((
            offset: offset,
            length: length,
            id: id,
            fallback: rawText.substring(offset, offset + length),
          ));
        }
      } else {
        plain.add(e);
      }
    }

    // Fallback spans become a single PUA code unit; entities after them shift
    // left by (fallbackLength - 1) per emoji.
    int mapped(int original) {
      var shifted = original;
      for (final c in customs) {
        if (c.offset < original) {
          shifted -= (c.length - 1);
        }
      }
      return shifted.clamp(0, rawText.length);
    }

    var newText = rawText;
    for (final c in customs.reversed) {
      final code = _next++;
      _codeForId[c.id] = code;
      _byCode[code] = (
        id: c.id,
        fallback: c.fallback.isEmpty ? '🙂' : c.fallback,
      );
      newText = newText.replaceRange(
        c.offset,
        c.offset + c.length,
        String.fromCharCode(code),
      );
    }

    for (final e in plain) {
      final type = (e['type'] is Map)
          ? (e['type'] as Map)['@type'] as String?
          : null;
      if (type == null || type.isEmpty) continue;
      final offset = (e['offset'] as num?)?.toInt() ?? 0;
      final length = (e['length'] as num?)?.toInt() ?? 0;
      if (offset < 0 || length <= 0) continue;
      final newOffset = mapped(offset);
      final newEnd = mapped(offset + length);
      if (newEnd <= newOffset) continue;
      final typeJson = e['type'] is Map
          ? (e['type'] as Map)
          : const <String, dynamic>{};
      final rawFormattingType = typeJson['formatting_type'];
      _entities.add(
        _ComposerTextEntity(
          offset: newOffset,
          length: newEnd - newOffset,
          type: type,
          url: type == 'textEntityTypeTextUrl'
              ? '${typeJson['url'] ?? ''}'
              : null,
          unixTime: type == 'textEntityTypeDateTime'
              ? (typeJson['unix_time'] as num?)?.toInt()
              : null,
          formattingType:
              type == 'textEntityTypeDateTime' && rawFormattingType is Map
              ? Map<String, dynamic>.from(rawFormattingType)
              : null,
          preserveDateText:
              type == 'textEntityTypeDateTime' && rawFormattingType == null,
        ),
      );
    }
    for (final type in _entities.map((entity) => entity.type).toSet()) {
      _mergeEntities(type);
    }

    _lastText = newText;
    super.value = sanitizeTextEditingValue(
      TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      ),
    );
  }

  /// Inserts a custom emoji at the current selection.
  void insertCustomEmoji(int id, String fallback) {
    var code = _codeForId[id];
    if (code == null) {
      code = _next++;
      _codeForId[id] = code;
      _byCode[code] = (id: id, fallback: fallback.isEmpty ? '🙂' : fallback);
    }
    final ch = String.fromCharCode(code);
    final sel = selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final newText = text.replaceRange(start, end, ch);
    value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + ch.length),
    );
  }

  /// Appending external plain text must not extend a trailing link, mention
  /// or style. A normal keystroke at the same position inherits that style.
  bool appendPlainSuffix(String suffix) {
    if (suffix.isEmpty || suffix.codeUnits.any(_byCode.containsKey))
      return false;
    final updated = text + suffix;
    _editRevision++;
    _lastText = updated;
    super.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: updated.length),
    );
    return true;
  }

  /// Inserts plain text (e.g. a standard unicode emoji) at the selection.
  void insertText(String s) {
    insertFormattedText(s);
  }

  /// Inserts text at the selection and optionally applies one entity over it.
  void insertFormattedText(String s, {String? type}) {
    final sel = selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final newText = text.replaceRange(start, end, s);
    final nextValue = sanitizeTextEditingValue(
      TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start + s.length),
      ),
    );
    if (type == null) {
      value = nextValue;
    } else {
      _editRevision++;
      _lastText = nextValue.text;
      super.value = nextValue;
    }
    if (type != null && s.isNotEmpty) {
      _entities.add(
        _ComposerTextEntity(offset: start, length: s.length, type: type),
      );
      _mergeEntities(type);
    }
    notifyListeners();
  }

  bool get hasContent => text.trim().isNotEmpty;

  bool get hasSelection {
    final sel = selection;
    return sel.isValid && !sel.isCollapsed;
  }

  bool selectionHasFormat(String type) {
    final sel = selection;
    if (!sel.isValid || sel.isCollapsed) return false;
    var start = sel.start < sel.end ? sel.start : sel.end;
    var end = sel.start < sel.end ? sel.end : sel.start;
    // Block-quote entities span full lines — check the line-extended range.
    if (type == 'textEntityTypeBlockQuote') {
      final lineRange = _lineRange(start, end);
      start = lineRange.$1;
      end = lineRange.$2;
    }
    return _rangeFullyCovered(type, start, end);
  }

  /// Toggles [type] over the current selection, or over [start]/[end] when
  /// provided (context menus / dialogs often clear the live selection first).
  void toggleFormat(String type, {int? start, int? end}) {
    final range = _resolveFormatRange(start: start, end: end);
    if (range == null) return;
    var lo = range.$1;
    var hi = range.$2;

    // Block-quote entities must span full lines; TDLib ignores them otherwise.
    if (type == 'textEntityTypeBlockQuote') {
      final lineRange = _lineRange(lo, hi);
      lo = lineRange.$1;
      hi = lineRange.$2;
    }

    if (_rangeFullyCovered(type, lo, hi)) {
      _removeFormat(type, lo, hi);
    } else {
      _entities.add(
        _ComposerTextEntity(offset: lo, length: hi - lo, type: type),
      );
      _mergeEntities(type);
    }
    _notifyFormatChanged(lo, hi);
  }

  /// Expands [lo..hi] to cover full lines (from \n boundary to \n boundary).
  /// Returns (lo, hi) where lo is the start of the line and hi is the end of
  /// the line (or end of text).
  (int, int) _lineRange(int lo, int hi) {
    // Expand lo back to previous \n (or 0).
    while (lo > 0 && text[lo - 1] != '\n') {
      lo--;
    }
    // Expand hi forward to next \n (or text.length).
    while (hi < text.length && text[hi] != '\n') {
      hi++;
    }
    return (lo, hi);
  }

  void formatRange(int start, int end, String type) {
    if (start < 0 || end > text.length || start >= end) return;
    _entities.add(
      _ComposerTextEntity(offset: start, length: end - start, type: type),
    );
    _mergeEntities(type);
    notifyListeners();
  }

  /// Applies a text URL entity over the current selection or [start]/[end].
  void applyTextUrl(String url, {int? start, int? end}) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final range = _resolveFormatRange(start: start, end: end);
    if (range == null) return;
    final lo = range.$1;
    final hi = range.$2;
    _removeFormat('textEntityTypeTextUrl', lo, hi);
    _entities.add(
      _ComposerTextEntity(
        offset: lo,
        length: hi - lo,
        type: 'textEntityTypeTextUrl',
        url: trimmed,
      ),
    );
    _mergeEntities('textEntityTypeTextUrl');
    _notifyFormatChanged(lo, hi);
  }

  /// Wraps the selection (or inserts [label]) as a date/time entity.
  void applyDateTime({
    required int unixTime,
    required String label,
    Map<String, dynamic>? formattingType,
    int? start,
    int? end,
  }) {
    final fmt =
        formattingType ??
        const {
          '@type': 'dateTimeFormattingTypeAbsolute',
          'time_precision': {'@type': 'dateTimePartPrecisionNone'},
          'date_precision': {'@type': 'dateTimePartPrecisionLong'},
          'show_day_of_week': false,
        };
    final range = _resolveFormatRange(start: start, end: end);
    if (range != null) {
      final lo = range.$1;
      final hi = range.$2;
      _removeFormat('textEntityTypeDateTime', lo, hi);
      _entities.add(
        _ComposerTextEntity(
          offset: lo,
          length: hi - lo,
          type: 'textEntityTypeDateTime',
          unixTime: unixTime,
          // Existing selected text is a custom label. TDLib documents null
          // formatting_type as the way to keep that original text unchanged.
          preserveDateText: true,
        ),
      );
      _mergeEntities('textEntityTypeDateTime');
      _notifyFormatChanged(lo, hi);
      return;
    }
    if (label.isEmpty) return;
    final sel = selection;
    final insertAt = sel.isValid ? sel.start : text.length;
    final insertEnd = sel.isValid ? sel.end : text.length;
    final newText = text.replaceRange(insertAt, insertEnd, label);
    value = sanitizeTextEditingValue(
      TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: insertAt + label.length),
      ),
    );
    _entities.add(
      _ComposerTextEntity(
        offset: insertAt,
        length: label.length,
        type: 'textEntityTypeDateTime',
        unixTime: unixTime,
        formattingType: fmt,
      ),
    );
    _mergeEntities('textEntityTypeDateTime');
    notifyListeners();
  }

  void clearFormatting() {
    if (_entities.isEmpty) return;
    _entities.clear();
    notifyListeners();
  }

  /// Clears formatting entities that intersect the current selection or range.
  void clearFormattingInSelection({int? start, int? end}) {
    final range = _resolveFormatRange(start: start, end: end);
    if (range == null || _entities.isEmpty) return;
    final lo = range.$1;
    final hi = range.$2;
    final types = _entities.map((e) => e.type).toSet();
    for (final type in types) {
      // For block-quote, expand to full lines so the whole entity is removed.
      if (type == 'textEntityTypeBlockQuote') {
        final lineRange = _lineRange(lo, hi);
        _removeFormat(type, lineRange.$1, lineRange.$2);
      } else {
        _removeFormat(type, lo, hi);
      }
    }
    _notifyFormatChanged(lo, hi);
  }

  bool selectionHasAnyFormatInRange(int start, int end) {
    if (start >= end) return false;
    return _entities.any((e) => e.offset < end && e.end > start);
  }

  bool get selectionHasAnyFormat {
    if (!hasSelection) return false;
    final start = selection.start < selection.end
        ? selection.start
        : selection.end;
    final end = selection.start < selection.end
        ? selection.end
        : selection.start;
    return selectionHasAnyFormatInRange(start, end);
  }

  (int, int)? _resolveFormatRange({int? start, int? end}) {
    if (start != null && end != null) {
      final lo = start < end ? start : end;
      final hi = start < end ? end : start;
      if (lo < 0 || hi > text.length || lo >= hi) return null;
      return (lo, hi);
    }
    final sel = selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    final lo = sel.start < sel.end ? sel.start : sel.end;
    final hi = sel.start < sel.end ? sel.end : sel.start;
    if (lo < 0 || hi > text.length || lo >= hi) return null;
    return (lo, hi);
  }

  /// Restores caret after the formatted range and notifies so [buildTextSpan]
  /// repaints. Collapses selection so decorations aren't hidden under the
  /// selection highlight; context-menu clicks often clear selection first.
  void _notifyFormatChanged(int start, int end) {
    _editRevision++;
    final next = sanitizeTextEditingValue(
      value.copyWith(selection: TextSelection.collapsed(offset: end)),
    );
    _lastText = next.text;
    // Always assign through super so EditableText rebuilds styled spans even
    // when the collapsed caret already matched.
    if (next == value) {
      notifyListeners();
      return;
    }
    super.value = next;
  }

  /// Converts the field to (plainText, entities) for inputMessageText.
  (String, List<Map<String, dynamic>>) toFormatted() {
    // Ordinary text has no UTF-16 remapping or entity serialization to do.
    if (_byCode.isEmpty && _entities.isEmpty) return (text, const []);
    final buf = StringBuffer();
    final entities = <Map<String, dynamic>>[];
    final outputOffsets = List<int>.filled(text.length + 1, 0);
    var outLen = 0; // UTF-16 length written so far
    for (var i = 0; i < text.length; i++) {
      outputOffsets[i] = outLen;
      final unit = text.codeUnitAt(i);
      final emoji = _byCode[unit];
      if (emoji != null) {
        final fb = emoji.fallback;
        entities.add({
          '@type': 'textEntity',
          'offset': outLen,
          'length': fb.length,
          'type': {
            '@type': 'textEntityTypeCustomEmoji',
            'custom_emoji_id': emoji.id.toString(),
          },
        });
        buf.write(fb);
        outLen += fb.length;
      } else {
        buf.writeCharCode(unit);
        outLen += 1;
      }
    }
    outputOffsets[text.length] = outLen;
    for (final entity in _validEntities()) {
      final offset = outputOffsets[entity.offset];
      final end = outputOffsets[entity.end];
      if (end <= offset) continue;
      entities.add(entity.toTdJson(offset, end - offset));
    }
    return (buf.toString(), entities);
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final composing = value.composing;
    final showComposing =
        withComposing && value.isComposingRangeValid && !composing.isCollapsed;
    final entities = _validEntities();
    if (_byCode.isEmpty && entities.isEmpty) {
      if (!showComposing) {
        return TextSpan(style: style, text: text);
      }
      final composingStyle =
          style?.merge(const TextStyle(decoration: TextDecoration.underline)) ??
          const TextStyle(decoration: TextDecoration.underline);
      return TextSpan(
        style: style,
        children: [
          TextSpan(text: composing.textBefore(text)),
          TextSpan(style: composingStyle, text: composing.textInside(text)),
          TextSpan(text: composing.textAfter(text)),
        ],
      );
    }

    final cuts = <int>{0, text.length};
    for (var i = 0; i < text.length; i++) {
      if (_byCode.containsKey(text.codeUnitAt(i))) {
        cuts.add(i);
        cuts.add(i + 1);
      }
    }
    for (final entity in entities) {
      cuts.add(entity.offset);
      cuts.add(entity.end);
    }
    if (showComposing) {
      cuts.add(composing.start);
      cuts.add(composing.end);
    }
    final orderedCuts = cuts.toList()..sort();

    final composingStyle =
        style?.merge(const TextStyle(decoration: TextDecoration.underline)) ??
        const TextStyle(decoration: TextDecoration.underline);
    final spans = <InlineSpan>[];
    for (var i = 0; i < orderedCuts.length - 1; i++) {
      final start = orderedCuts[i];
      final end = orderedCuts[i + 1];
      if (start >= end) continue;
      if (end == start + 1) {
        final emoji = _byCode[text.codeUnitAt(start)];
        if (emoji != null) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: CustomEmojiView(
                id: emoji.id,
                // 与正文行高（fontSize 16 × height 1.35 ≈ 21.6）对齐：
                // 表情不改变行高，光标在表情旁输入/删除时不会上下跳。
                color: style?.color,
              ),
            ),
          );
          continue;
        }
      }
      final active = entities
          .where((entity) => entity.offset < end && entity.end > start)
          .toList(growable: false);
      final inComposing =
          showComposing && start >= composing.start && end <= composing.end;
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: inComposing
              ? composingStyle.merge(_entityStyle(context, active, style))
              : _entityStyle(context, active, style),
        ),
      );
    }
    return TextSpan(style: style, children: spans);
  }

  /// Applies a text edit ([oldText] → [newText]) to the entity list with
  /// rich-text semantics:
  /// - 纯插入且光标位于实体末尾/内部 → 实体按 delta 扩展（格式跟随光标，
  ///   在加粗里继续打字仍是加粗，与官方一致）；
  /// - 选区替换/删除 → 实体按编辑区间正确切分（保留两侧、丢弃空段，
  ///   被替换文本的样式延续到新文本）；
  /// - 编辑区间之后的实体统一平移 delta；之前的不动；
  /// - 输入法合成过程按同一规则处理（合成文本继承光标处格式，提交时
  ///   按替换语义收敛），不做逐次漂移；
  /// - 被删除的自定义表情占位同步从 `_byCode`/`_codeForId` 清理。
  void _applyEdit(String oldText, String newText) {
    if (oldText == newText) return;
    _editRevision++;
    var prefix = 0;
    final shortest = oldText.length < newText.length
        ? oldText.length
        : newText.length;
    while (prefix < shortest &&
        oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }

    var oldSuffix = oldText.length;
    var newSuffix = newText.length;
    while (oldSuffix > prefix &&
        newSuffix > prefix &&
        oldText.codeUnitAt(oldSuffix - 1) ==
            newText.codeUnitAt(newSuffix - 1)) {
      oldSuffix--;
      newSuffix--;
    }

    // 清理被删除的自定义表情占位（PUA）：仅在文本变化时执行。
    final presentCodes = <int>{};
    for (var i = 0; i < newText.length; i++) {
      final unit = newText.codeUnitAt(i);
      if (_byCode.containsKey(unit)) presentCodes.add(unit);
    }
    if (presentCodes.length != _byCode.length) {
      _byCode.removeWhere((code, _) => !presentCodes.contains(code));
      _codeForId.removeWhere((_, code) => !presentCodes.contains(code));
    }

    if (_entities.isEmpty) return;

    final delta = newSuffix - oldSuffix;
    final insertLen = newSuffix - prefix;
    final removeLen = oldSuffix - prefix;
    final pureInsert = removeLen == 0;
    final next = <_ComposerTextEntity>[];
    for (final entity in _entities) {
      final start = entity.offset;
      final end = entity.end;
      // 编辑区间之前：保持不变。（纯插入且光标恰在实体末尾时该实体应
      // 扩展，不能走这里。）
      if (end < prefix || (end == prefix && !pureInsert)) {
        next.add(entity);
        continue;
      }
      // 编辑区间之后：整体平移。
      if (start >= oldSuffix) {
        next.add(entity.copyWith(offset: start + delta));
        continue;
      }
      // 与编辑区间相交。
      if (pureInsert) {
        // 光标在 prefix：实体覆盖光标前字符（start < prefix <= end）则
        // 扩展；start == prefix 的实体已在上面的平移分支处理。
        if (start < prefix && end >= prefix) {
          next.add(entity.copyWith(length: end + delta - start));
        } else {
          next.add(entity);
        }
        continue;
      }
      // 替换/删除：[prefix, oldSuffix) → [prefix, newSuffix)。新文本继承
      // “光标处（=prefix）字符”的样式。
      final coversCaret = start <= prefix && end > prefix;
      if (start < prefix) {
        final leftEnd = coversCaret ? prefix + insertLen : prefix;
        if (leftEnd > start) {
          next.add(entity.copyWith(length: leftEnd - start));
        }
      } else if (coversCaret && start == prefix) {
        // 实体从光标处开始且覆盖被替换文本：新文本继承，向后扩展。
        final newEnd = end + delta;
        if (newEnd > prefix) {
          next.add(entity.copyWith(offset: prefix, length: newEnd - prefix));
        }
      }
      if (end > oldSuffix) {
        final rightStart = newSuffix;
        final rightEnd = end + delta;
        if (rightEnd > rightStart) {
          next.add(
            entity.copyWith(offset: rightStart, length: rightEnd - rightStart),
          );
        }
      }
    }
    _entities
      ..clear()
      ..addAll(
        next.where(
          (entity) => entity.offset >= 0 && entity.end <= newText.length,
        ),
      );
    for (final type in _entities.map((entity) => entity.type).toSet()) {
      _mergeEntities(type);
    }
  }

  List<_ComposerTextEntity> _validEntities() {
    return _entities
        .where(
          (entity) =>
              entity.offset >= 0 &&
              entity.length > 0 &&
              entity.offset < text.length &&
              entity.end <= text.length,
        )
        .toList()
      ..sort((a, b) {
        final start = a.offset.compareTo(b.offset);
        return start != 0 ? start : b.length.compareTo(a.length);
      });
  }

  bool _rangeFullyCovered(String type, int start, int end) {
    final ranges =
        _entities
            .where(
              (entity) =>
                  entity.type == type &&
                  entity.offset < end &&
                  entity.end > start,
            )
            .map(
              (entity) => (
                start: entity.offset < start ? start : entity.offset,
                end: entity.end > end ? end : entity.end,
              ),
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    var cursor = start;
    for (final range in ranges) {
      if (range.start > cursor) return false;
      if (range.end > cursor) cursor = range.end;
      if (cursor >= end) return true;
    }
    return false;
  }

  void _removeFormat(String type, int start, int end) {
    final next = <_ComposerTextEntity>[];
    for (final entity in _entities) {
      if (entity.type != type || entity.end <= start || entity.offset >= end) {
        next.add(entity);
        continue;
      }
      if (entity.offset < start) {
        next.add(entity.copyWith(length: start - entity.offset));
      }
      if (entity.end > end) {
        next.add(entity.copyWith(offset: end, length: entity.end - end));
      }
    }
    _entities
      ..clear()
      ..addAll(next);
  }

  void _mergeEntities(String type) {
    final same = _entities.where((entity) => entity.type == type).toList()
      ..sort((a, b) => a.offset.compareTo(b.offset));
    final other = _entities.where((entity) => entity.type != type).toList();
    final merged = <_ComposerTextEntity>[];
    for (final entity in same) {
      final canMerge =
          merged.isNotEmpty &&
          entity.offset <= merged.last.end &&
          entity.url == merged.last.url &&
          entity.unixTime == merged.last.unixTime &&
          entity.preserveDateText == merged.last.preserveDateText &&
          mapEquals(entity.formattingType, merged.last.formattingType);
      if (!canMerge) {
        merged.add(entity);
      } else if (entity.end > merged.last.end) {
        merged.last.length = entity.end - merged.last.offset;
      }
    }
    _entities
      ..clear()
      ..addAll(other)
      ..addAll(merged);
  }

  TextStyle? _entityStyle(
    BuildContext context,
    List<_ComposerTextEntity> active,
    TextStyle? baseStyle,
  ) {
    var style = baseStyle;
    final decorations = <TextDecoration>[];
    for (final entity in active) {
      switch (entity.type) {
        case 'textEntityTypeBold':
          style = (style ?? const TextStyle()).copyWith(
            fontWeight: FontWeight.w700,
          );
        case 'textEntityTypeItalic':
          style = (style ?? const TextStyle()).copyWith(
            fontStyle: FontStyle.italic,
          );
        case 'textEntityTypeUnderline':
          decorations.add(TextDecoration.underline);
        case 'textEntityTypeStrikethrough':
          decorations.add(TextDecoration.lineThrough);
        case 'textEntityTypeCode':
        case 'textEntityTypePre':
        case 'textEntityTypePreCode':
          style = MessagePresentationStyle.code(
            context,
            style ?? const TextStyle(),
            listen: false,
          );
        case 'textEntityTypeSpoiler':
          final color = style?.color ?? Colors.black;
          style = (style ?? const TextStyle()).copyWith(
            color: color.withValues(alpha: 0.08),
            backgroundColor: color.withValues(alpha: 0.28),
          );
        case 'textEntityTypeBlockQuote':
          style = (style ?? const TextStyle()).copyWith(
            backgroundColor: Colors.black.withValues(alpha: 0.06),
          );
        case 'textEntityTypeTextUrl':
        case 'textEntityTypeDateTime':
          style = (style ?? const TextStyle()).copyWith(
            color: context.colors.action,
          );
          decorations.add(TextDecoration.underline);
      }
    }
    if (decorations.isNotEmpty) {
      style = (style ?? const TextStyle()).copyWith(
        decoration: TextDecoration.combine(decorations),
        decorationColor: style?.color,
      );
    }
    return style;
  }
}
