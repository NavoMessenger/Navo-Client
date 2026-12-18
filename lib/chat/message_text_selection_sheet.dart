import 'package:flutter/material.dart';

import '../components/confirm_dialog.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'composer_format_menu.dart';
import 'navo_links.dart';
import 'package:navo/components/navo_glass_components.dart';

/// Mobile text selection surface opened from the message action menu.
///
/// The sheet deliberately uses one native [TextField] selection host. A
/// SelectableText.rich tree inside a sheet can lose the platform selection
/// overlay on Android/iOS when the gesture arena is also handling the sheet.
/// The composer already uses this EditableText path reliably.
Future<void> showMessageTextSelectionSheet(
  BuildContext context,
  ChatMessage message,
) async {
  await showGlassSheet<void>(
    context: context,
    showDragHandle: true,
    enableDrag: false,
    isScrollable: false,
    // Selection handles and the native toolbar must receive the complete
    // pointer sequence.
    useSafeArea: true,
    builder: (_) => MessageTextSelectionSheet(message: message),
  );
}

class MessageTextSelectionSheet extends StatefulWidget {
  const MessageTextSelectionSheet({super.key, required this.message});

  final ChatMessage message;

  @override
  State<MessageTextSelectionSheet> createState() =>
      _MessageTextSelectionSheetState();
}

class _MessageTextSelectionSheetState extends State<MessageTextSelectionSheet> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  final _textFieldKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: NavoLinks.project(widget.message.text, widget.message.textEntities).$1);
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// Use the exact mobile toolbar path used by the composer. In particular it
  /// wraps the toolbar in [SoftKeyboardKeepAlive]; the app-wide outside-tap
  /// handler otherwise unfocuses this read-only editor before the toolbar
  /// callback runs, making Copy/Select all appear clickable but do nothing.
  Widget _contextMenuBuilder(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    return mobileComposerContextMenu(editableTextState);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.78,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 10, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t(AppStringKeys.messageActionSelectText),
                        style: AppTextStyle.title(
                          c.textPrimary,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                    NavoGlassIconButton(
                      tooltip: AppStrings.t(AppStringKeys.countryPickerCancel),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close, color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                  child: TextField(
                    key: _textFieldKey,
                    controller: _controller,
                    focusNode: _focusNode,
                    readOnly: true,
                    enableInteractiveSelection: true,
                    minLines: 1,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    scrollPadding: const EdgeInsets.only(bottom: 32),
                    style: AppTextStyle.body(
                      c.textPrimary,
                    ).copyWith(height: 1.35),
                    strutStyle: const StrutStyle(
                      height: 1.35,
                      forceStrutHeight: true,
                    ),
                    textAlignVertical: TextAlignVertical.top,
                    contextMenuBuilder: _contextMenuBuilder,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isCollapsed: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
