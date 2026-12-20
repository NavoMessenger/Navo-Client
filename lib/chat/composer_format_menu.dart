//
//  composer_format_menu.dart
//
//  Official-style composer text formatting: context-menu items + desktop
//  shortcuts shared by ChatInputBar and MediaSendSheet captions.
//

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/l10n/app_localizations.dart';

import 'package:navo/theme/app_theme.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import 'emoji_text_controller.dart';
import 'telegram_url.dart';

/// TDLib declares `textEntityTypeDateTime.unix_time` as a signed int32.
/// Keep the picker on complete local days that every supported time can encode.
const int tdDateTimeUnixMax = 0x7fffffff;

DateTime latestTdDateTimeFullLocalDay() {
  final limit = DateTime.fromMillisecondsSinceEpoch(
    tdDateTimeUnixMax * Duration.millisecondsPerSecond,
  );
  return DateTime(
    limit.year,
    limit.month,
    limit.day,
  ).subtract(const Duration(days: 1));
}

/// 长按菜单里的“粘贴”按钮项。
///
/// 移动端（iOS/Android）原样返回框架默认项：框架默认粘贴是单次读取
/// Clipboard + 框架自身插入，与普通 TextField 完全一致，两端可用；
/// 自定义“先媒体后文本”拦截会引入双读/时序问题，导致长按“粘贴”失效。
/// 桌面端交给调用方的媒体优先处理器（Cmd/Ctrl+V 同链路，无权限模型）。
ContextMenuButtonItem composerPasteItem(
  ContextMenuButtonItem item, {
  required bool desktop,
  required VoidCallback onDesktopPaste,
}) {
  if (item.type != ContextMenuButtonType.paste) return item;
  if (!desktop) return item;
  return ContextMenuButtonItem(
    type: item.type,
    label: item.label,
    onPressed: onDesktopPaste,
  );
}

/// Platform selection menu with composer formatting when editable text is selected.
Widget mobileComposerContextMenu(
  EditableTextState editableTextState, {
  VoidCallback? onPaste,
  EmojiTextEditingController? controller,
  VoidCallback? onChanged,
}) {
  // SoftKeyboardKeepAlive 标记：应用全局的“点击外部收起键盘”逻辑
  // （_KeyboardDismissOnTap）会放过命中该标记的点击——菜单按钮点击
  // 因此不会触发 unfocus/键盘消失，按钮回调得以执行。
  final stockToolbar = AdaptiveTextSelectionToolbar.editable(
    clipboardStatus: editableTextState.clipboardStatus.value,
    onCopy: editableTextState.copyEnabled
        ? () => editableTextState.copySelection(SelectionChangedCause.toolbar)
        : null,
    onCut: editableTextState.cutEnabled
        ? () => editableTextState.cutSelection(SelectionChangedCause.toolbar)
        : null,
    // 传入 onPaste 时走应用自定义粘贴（剪贴板媒体优先，图片/视频/文件
    // 均可发送），并始终显示“粘贴”按钮（剪贴板仅含媒体、无文本时也可点）。
    onPaste: onPaste != null
        ? () => onPaste()
        : editableTextState.pasteEnabled
        ? () => editableTextState.pasteText(SelectionChangedCause.toolbar)
        : null,
    onSelectAll: editableTextState.selectAllEnabled
        ? () => editableTextState.selectAll(SelectionChangedCause.toolbar)
        : null,
    onLookUp: editableTextState.lookUpEnabled
        ? () => editableTextState.lookUpSelection(SelectionChangedCause.toolbar)
        : null,
    onSearchWeb: editableTextState.searchWebEnabled
        ? () => editableTextState.searchWebForSelection(
            SelectionChangedCause.toolbar,
          )
        : null,
    onShare: editableTextState.shareEnabled
        ? () => editableTextState.shareSelection(SelectionChangedCause.toolbar)
        : null,
    // _startLiveTextInput 为框架私有 API，移动端菜单不展示 Live Text 按钮。
    onLiveTextInput: null,
    anchors: editableTextState.contextMenuAnchors,
  );
  final value = editableTextState.textEditingValue;
  final hasSelection = value.selection.isValid && !value.selection.isCollapsed;
  final isComposing =
      value.isComposingRangeValid && !value.composing.isCollapsed;
  return SoftKeyboardKeepAlive(
    child:
        controller != null &&
            !editableTextState.widget.readOnly &&
            hasSelection &&
            !isComposing
        ? buildComposerFormatToolbar(
            context: editableTextState.context,
            editableTextState: editableTextState,
            controller: controller,
            baseItems: stockToolbar.buttonItems!,
            onChanged: onChanged,
            mobile: true,
          )
        : stockToolbar,
  );
}

// MARK: - Intents

class ComposerFormatToggleIntent extends Intent {
  const ComposerFormatToggleIntent(this.type);
  final String type;
}

class ComposerFormatClearIntent extends Intent {
  const ComposerFormatClearIntent();
}

class ComposerFormatLinkIntent extends Intent {
  const ComposerFormatLinkIntent();
}

class ComposerFormatDateIntent extends Intent {
  const ComposerFormatDateIntent();
}

// MARK: - Shortcuts

/// Desktop format shortcuts aligned with official Telegram macOS / desktop.
Map<ShortcutActivator, Intent> composerFormatShortcuts() {
  if (!isDesktopPlatform) return const {};
  final meta = Platform.isMacOS;
  SingleActivator act(LogicalKeyboardKey key, {bool shift = false}) =>
      SingleActivator(key, meta: meta, control: !meta, shift: shift);
  return {
    act(LogicalKeyboardKey.keyB): const ComposerFormatToggleIntent(
      'textEntityTypeBold',
    ),
    act(LogicalKeyboardKey.keyI): const ComposerFormatToggleIntent(
      'textEntityTypeItalic',
    ),
    act(LogicalKeyboardKey.keyU, shift: true): const ComposerFormatToggleIntent(
      'textEntityTypeUnderline',
    ),
    act(LogicalKeyboardKey.keyX, shift: true): const ComposerFormatToggleIntent(
      'textEntityTypeStrikethrough',
    ),
    act(LogicalKeyboardKey.keyP, shift: true): const ComposerFormatToggleIntent(
      'textEntityTypeSpoiler',
    ),
    act(LogicalKeyboardKey.keyK, shift: true): const ComposerFormatToggleIntent(
      'textEntityTypeCode',
    ),
    act(LogicalKeyboardKey.keyI, shift: true): const ComposerFormatToggleIntent(
      'textEntityTypeBlockQuote',
    ),
    act(LogicalKeyboardKey.keyU): const ComposerFormatLinkIntent(),
  };
}

Map<Type, Action<Intent>> composerFormatActions({
  required BuildContext context,
  required EmojiTextEditingController controller,
  VoidCallback? onChanged,
}) {
  void bump() => onChanged?.call();
  return {
    ComposerFormatToggleIntent: CallbackAction<ComposerFormatToggleIntent>(
      onInvoke: (intent) {
        controller.toggleFormat(intent.type);
        bump();
        return null;
      },
    ),
    ComposerFormatClearIntent: CallbackAction<ComposerFormatClearIntent>(
      onInvoke: (_) {
        controller.clearFormattingInSelection();
        bump();
        return null;
      },
    ),
    ComposerFormatLinkIntent: CallbackAction<ComposerFormatLinkIntent>(
      onInvoke: (_) {
        final sel = controller.selection;
        final hasSel = sel.isValid && !sel.isCollapsed;
        unawaited(
          _promptAndApplyLink(
            context,
            controller,
            bump,
            start: hasSel ? (sel.start < sel.end ? sel.start : sel.end) : null,
            end: hasSel ? (sel.start < sel.end ? sel.end : sel.start) : null,
          ),
        );
        return null;
      },
    ),
    ComposerFormatDateIntent: CallbackAction<ComposerFormatDateIntent>(
      onInvoke: (_) {
        final sel = controller.selection;
        final hasSel = sel.isValid && !sel.isCollapsed;
        unawaited(
          _promptAndApplyDate(
            context,
            controller,
            bump,
            start: hasSel ? (sel.start < sel.end ? sel.start : sel.end) : null,
            end: hasSel ? (sel.start < sel.end ? sel.end : sel.start) : null,
          ),
        );
        return null;
      },
    ),
  };
}

// MARK: - Context menu

/// Builds the composer selection toolbar with cut/copy/paste + format actions.
///
/// Both platforms use the captured selection range. Desktop applies on
/// pointer down to avoid its toolbar-dismiss race. Mobile uses platform
/// buttons and their overflow navigation.
Widget buildComposerFormatToolbar({
  required BuildContext context,
  required EditableTextState editableTextState,
  required EmojiTextEditingController controller,
  required List<ContextMenuButtonItem> baseItems,
  VoidCallback? onChanged,
  bool mobile = false,
}) {
  // [context] belongs to the transient selection-toolbar overlay and becomes
  // unmounted as soon as a button hides the toolbar. Dialog workflows must use
  // the EditableText context, which stays mounted while the composer exists;
  // otherwise the post-picker mounted check returns before applying the entity.
  final editorContext = editableTextState.context;
  final sel = editableTextState.textEditingValue.selection;
  final hasSel = sel.isValid && !sel.isCollapsed;
  final snapStart = hasSel ? (sel.start < sel.end ? sel.start : sel.end) : 0;
  final snapEnd = hasSel ? (sel.start < sel.end ? sel.end : sel.start) : 0;
  final hasFmt =
      hasSel && controller.selectionHasAnyFormatInRange(snapStart, snapEnd);

  void bump() => onChanged?.call();
  void hide() {
    // Defer so the pointer-up of this click isn't treated as a tap-outside
    // that races with format application.
    scheduleMicrotask(editableTextState.hideToolbar);
  }

  void toggle(String type) {
    debugPrint(
      '[ComposerFormat] toggle $type range=$snapStart-$snapEnd '
      'textLen=${controller.text.length} hasSel=$hasSel',
    );
    controller.toggleFormat(type, start: snapStart, end: snapEnd);
    debugPrint(
      '[ComposerFormat] after → entities=${controller.toFormatted().$2.length}',
    );
  }

  ContextMenuButtonItem formatItem({
    required String labelKey,
    required VoidCallback apply,
  }) {
    var ran = false;
    return ContextMenuButtonItem(
      label: AppStrings.t(labelKey),
      onPressed: () {
        if (ran) return;
        ran = true;
        apply();
        bump();
        hide();
      },
    );
  }

  final quote = formatItem(
    labelKey: AppStringKeys.composerFormatQuote,
    apply: () => toggle('textEntityTypeBlockQuote'),
  );
  final spoiler = formatItem(
    labelKey: AppStringKeys.composerFormatSpoiler,
    apply: () => toggle('textEntityTypeSpoiler'),
  );
  final formatItems = <ContextMenuButtonItem>[
    if (hasFmt)
      formatItem(
        labelKey: AppStringKeys.composerFormatClear,
        apply: () => controller.clearFormattingInSelection(
          start: snapStart,
          end: snapEnd,
        ),
      ),
    if (hasSel) ...[
      formatItem(
        labelKey: AppStringKeys.composerFormatStrikethrough,
        apply: () => toggle('textEntityTypeStrikethrough'),
      ),
      formatItem(
        labelKey: AppStringKeys.composerFormatUnderline,
        apply: () => toggle('textEntityTypeUnderline'),
      ),
      spoiler,
      formatItem(
        labelKey: AppStringKeys.composerFormatMonospace,
        apply: () => toggle('textEntityTypeCode'),
      ),
      formatItem(
        labelKey: AppStringKeys.composerFormatItalic,
        apply: () => toggle('textEntityTypeItalic'),
      ),
      formatItem(
        labelKey: AppStringKeys.composerFormatBold,
        apply: () => toggle('textEntityTypeBold'),
      ),
      formatItem(
        labelKey: AppStringKeys.composerFormatLink,
        apply: () => unawaited(
          _promptAndApplyLink(
            editorContext,
            controller,
            bump,
            start: snapStart,
            end: snapEnd,
          ),
        ),
      ),
    ],
    formatItem(
      labelKey: AppStringKeys.composerFormatDate,
      apply: () => unawaited(
        _promptAndApplyDate(
          editorContext,
          controller,
          bump,
          start: hasSel ? snapStart : null,
          end: hasSel ? snapEnd : null,
        ),
      ),
    ),
    if (hasSel) quote,
  ];

  if (mobile) {
    bool isPrimary(ContextMenuButtonItem item) =>
        item.type == ContextMenuButtonType.cut ||
        item.type == ContextMenuButtonType.copy ||
        item.type == ContextMenuButtonType.selectAll;
    final anchors = editableTextState.contextMenuAnchors;
    final items = [
      ...baseItems.where(isPrimary),
      quote,
      spoiler,
      ...baseItems.where((item) => !isPrimary(item)),
      ...formatItems.where((item) => item != quote && item != spoiler),
    ];
    if (Theme.of(context).platform != TargetPlatform.android) {
      return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: anchors,
        buttonItems: items,
      );
    }
    final below = anchors.secondaryAnchor ?? anchors.primaryAnchor;
    final media = MediaQuery.of(context);
    const screenPadding = CupertinoTextSelectionToolbar.kToolbarScreenPadding;
    // Match the Material toolbar's placement, then keep its expanded list
    // within the space on that side of the selection.
    final aboveSpace =
        anchors.primaryAnchor.dy - media.padding.top - screenPadding - 16;
    final bottomInset = media.viewInsets.bottom + media.padding.bottom;
    final belowSpace =
        media.size.height -
        bottomInset -
        below.dy -
        TextSelectionToolbar.kToolbarContentDistanceBelow -
        screenPadding;
    final menuHeight = (aboveSpace >= 44 ? aboveSpace : belowSpace).clamp(
      44.0,
      double.infinity,
    );
    return TextSelectionToolbar(
      anchorAbove: anchors.primaryAnchor,
      anchorBelow: below,
      toolbarBuilder: (context, child) => Material(
        borderRadius: BorderRadius.circular(AppRadius.sheet),
        color: Theme.of(context).colorScheme.surface,
        clipBehavior: Clip.antiAlias,
        elevation: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: menuHeight),
          child: SingleChildScrollView(primary: false, child: child),
        ),
      ),
      children: AdaptiveTextSelectionToolbar.getAdaptiveButtons(
        context,
        items,
      ).toList(),
    );
  }

  return AdaptiveTextSelectionToolbar(
    anchors: editableTextState.contextMenuAnchors,
    children: [
      ...AdaptiveTextSelectionToolbar.getAdaptiveButtons(context, baseItems),
      for (final item in formatItems)
        Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => item.onPressed!(),
          child: CupertinoDesktopTextSelectionToolbarButton.text(
            onPressed: item.onPressed,
            text: item.label!,
          ),
        ),
    ],
  );
}

// MARK: - Dialogs

Future<void> _promptAndApplyLink(
  BuildContext context,
  EmojiTextEditingController controller,
  VoidCallback? onChanged, {
  int? start,
  int? end,
}) async {
  final range = start != null && end != null
      ? (start < end ? (start, end) : (end, start))
      : null;
  if (range == null && !controller.hasSelection) return;
  final snapStart = range?.$1;
  final snapEnd = range?.$2;
  final formKey = GlobalKey<_ComposerLinkDialogState>();
  final url = await showGlassDialog<String>(
    context: context,
    title: AppStringKeys.composerFormatLinkTitle,
    content: _ComposerLinkDialog(key: formKey),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(ctx).pop(),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.composerFormatLinkConfirm),
        emphasized: true,
        onTap: () {
          final normalized = formKey.currentState?.submit();
          if (normalized != null) Navigator.of(ctx).pop(normalized);
        },
      ),
    ],
  );
  if (url == null || url.trim().isEmpty) return;
  controller.applyTextUrl(url, start: snapStart, end: snapEnd);
  onChanged?.call();
}

Future<void> _promptAndApplyDate(
  BuildContext context,
  EmojiTextEditingController controller,
  VoidCallback? onChanged, {
  int? start,
  int? end,
}) async {
  final range = start != null && end != null
      ? (start < end ? (start, end) : (end, start))
      : (controller.hasSelection
            ? (
                controller.selection.start < controller.selection.end
                    ? controller.selection.start
                    : controller.selection.end,
                controller.selection.start < controller.selection.end
                    ? controller.selection.end
                    : controller.selection.start,
              )
            : null);
  final snapStart = range?.$1;
  final snapEnd = range?.$2;

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final lastDate = latestTdDateTimeFullLocalDay();
  final picked = await showDatePicker(
    context: context,
    initialDate: today,
    firstDate: today,
    lastDate: lastDate,
  );
  if (picked == null || !context.mounted) return;

  TimeOfDay? time;
  final withTime = await showGlassDialog<bool>(
    context: context,
    title: AppStringKeys.composerFormatDate,
    message: AppStringKeys.composerFormatDateIncludeTime,
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.composerFormatDateOnly),
        onTap: () => Navigator.of(ctx).pop(false),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.composerFormatDateAndTime),
        emphasized: true,
        onTap: () => Navigator.of(ctx).pop(true),
      ),
    ],
  );
  if (withTime == null || !context.mounted) return;
  final includeTime = withTime;
  if (includeTime) {
    time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 1))),
    );
    if (time == null || !context.mounted) return;
  }

  var local = DateTime(
    picked.year,
    picked.month,
    picked.day,
    time?.hour ?? 0,
    time?.minute ?? 0,
  );
  // Official behavior: only future instants. Clamp date-only to start of a
  // future day; with time, bump at least one minute past now.
  if (!includeTime) {
    if (!local.isAfter(today)) {
      local = today.add(const Duration(days: 1));
    }
  } else if (!local.isAfter(now)) {
    local = now.add(const Duration(minutes: 1));
  }
  final unix = local.millisecondsSinceEpoch ~/ 1000;
  assert(unix > 0 && unix <= tdDateTimeUnixMax);
  final locale = Localizations.localeOf(context).toString();
  final label = includeTime
      ? DateFormat.yMMMd(locale).add_Hm().format(local)
      : DateFormat.yMMMd(locale).format(local);
  final formattingType = <String, dynamic>{
    '@type': 'dateTimeFormattingTypeAbsolute',
    'time_precision': {
      '@type': includeTime
          ? 'dateTimePartPrecisionShort'
          : 'dateTimePartPrecisionNone',
    },
    'date_precision': {'@type': 'dateTimePartPrecisionLong'},
    'show_day_of_week': false,
  };
  controller.applyDateTime(
    unixTime: unix,
    label: label,
    formattingType: formattingType,
    start: snapStart,
    end: snapEnd,
  );
  onChanged?.call();
}

class _ComposerLinkDialog extends StatefulWidget {
  const _ComposerLinkDialog({super.key});

  @override
  State<_ComposerLinkDialog> createState() => _ComposerLinkDialogState();
}

class _ComposerLinkDialogState extends State<_ComposerLinkDialog> {
  final _controller = TextEditingController(text: 'https://');
  final _focus = FocusNode();
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: _controller.text.length,
        extentOffset: _controller.text.length,
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  String? submit() {
    final normalized = TelegramUrl.normalize(_controller.text);
    if (normalized == null) {
      setState(() {
        _error = AppStrings.t(AppStringKeys.composerFormatLinkInvalid);
      });
      return null;
    }
    return normalized;
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      keyboardType: TextInputType.url,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.done,
      autofocus: true,
      decoration: InputDecoration(
        prefixIcon: const Icon(NavoGlyph.link),
        errorMaxLines: 3,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        hintText: AppStrings.t(AppStringKeys.composerFormatLinkHint),
        errorText: _error,
      ),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      onSubmitted: (_) {
        final normalized = submit();
        if (normalized != null) Navigator.of(context).pop(normalized);
      },
    );
  }
}

/// Shifts TDLib entities after trimming leading/trailing whitespace from [raw].
List<Map<String, dynamic>> captionEntitiesForTrimmedText(
  String raw,
  String trimmed,
  List<Map<String, dynamic>> entities,
) {
  if (trimmed.isEmpty || entities.isEmpty) return const [];
  if (raw == trimmed) return entities;
  final lead = raw.indexOf(trimmed);
  if (lead < 0) return const [];
  final out = <Map<String, dynamic>>[];
  for (final e in entities) {
    final offset = (e['offset'] as num?)?.toInt() ?? 0;
    final length = (e['length'] as num?)?.toInt() ?? 0;
    var start = offset - lead;
    var end = start + length;
    if (end <= 0 || start >= trimmed.length) continue;
    if (start < 0) start = 0;
    if (end > trimmed.length) end = trimmed.length;
    if (end <= start) continue;
    final copy = Map<String, dynamic>.from(e);
    copy['offset'] = start;
    copy['length'] = end - start;
    out.add(copy);
  }
  return out;
}
