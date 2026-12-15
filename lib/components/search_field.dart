import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import 'app_icons.dart';
import 'desktop.dart';
import 'navo_feedback.dart';

/// A single quiet search surface, also usable with a native/custom editor.
/// No backdrop filter or extra shadow is needed for a text-entry control.
class NavoSearchSurface extends StatelessWidget {
  const NavoSearchSurface({
    super.key,
    required this.editor,
    this.trailing,
    this.onClear,
    this.height = 44,
  });

  final Widget editor;
  final Widget? trailing;
  final VoidCallback? onClear;
  final double height;

  @override
  Widget build(BuildContext context) {
    final hintColor = glassFieldHintColor(context);
    final minimum = math.max(
      height,
      MediaQuery.textScalerOf(context).scale(AppTextSize.body) + 20,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minimum),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: glassFieldFill(context),
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: NavoFieldOutline(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
            child: Row(
              children: [
                AppIcon(
                  HeroAppIcons.magnifyingGlass,
                  size: 18,
                  color: hintColor,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(child: editor),
                if (onClear != null)
                  TextFieldTapRegion(
                    child: DesktopClickable(
                      onTap: onClear,
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).deleteButtonTooltip,
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: SizedBox(
                        width: 44,
                        height: math.max(44, minimum),
                        child: Center(
                          child: AppIcon(
                            HeroAppIcons.circleXmark,
                            size: 18,
                            color: hintColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (trailing != null) ...[
                  const SizedBox(width: AppSpacing.md),
                  trailing!,
                  const SizedBox(width: AppSpacing.md),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Text-entry variant. Controllers, submit callbacks and focus remain owned by
/// the feature; this component only standardizes presentation and clear UI.
class NavoSearchField extends StatefulWidget {
  const NavoSearchField({
    super.key,
    required this.placeholder,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.trailing,
    this.autofocus = false,
    this.autocorrect = false,
    this.enabled = true,
    this.showClearButton = true,
    this.height = 44,
    this.textStyle,
    this.placeholderStyle,
    this.textInputAction = TextInputAction.search,
  });
  final String placeholder;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final Widget? trailing;
  final bool autofocus, autocorrect, enabled, showClearButton;
  final double height;
  final TextStyle? textStyle, placeholderStyle;
  final TextInputAction? textInputAction;

  @override
  State<NavoSearchField> createState() => _NavoSearchFieldState();
}

class _NavoSearchFieldState extends State<NavoSearchField> {
  final _ownedController = TextEditingController();
  TextEditingController get _controller =>
      widget.controller ?? _ownedController;

  late bool _hasText;

  @override
  void initState() {
    super.initState();
    _hasText = _controller.text.isNotEmpty;
    _controller.addListener(_syncClearButton);
  }

  @override
  void didUpdateWidget(NavoSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    (oldWidget.controller ?? _ownedController).removeListener(_syncClearButton);
    _hasText = _controller.text.isNotEmpty;
    _controller.addListener(_syncClearButton);
  }

  // EditableText handles composition and caret movement itself.
  void _syncClearButton() {
    final next = _controller.text.isNotEmpty;
    if (next != _hasText) setState(() => _hasText = next);
  }

  @override
  void dispose() {
    _controller.removeListener(_syncClearButton);
    _ownedController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return NavoSearchSurface(
      height: widget.height,
      trailing: widget.trailing,
      onClear: widget.enabled && widget.showClearButton && _hasText
          ? () {
              if (widget.onClear != null) {
                widget.onClear!();
              } else {
                _controller.clear();
                widget.onChanged?.call('');
              }
            }
          : null,
      editor: TextField(
        controller: _controller,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        autocorrect: widget.autocorrect,
        enabled: widget.enabled,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        textInputAction: widget.textInputAction,
        cursorColor: AppTheme.brand,
        style: widget.textStyle ?? AppTextStyle.body(c.textPrimary),
        decoration: InputDecoration(
          hintText: widget.placeholder,
          hintStyle:
              widget.placeholderStyle ??
              AppTextStyle.body(glassFieldHintColor(context)),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          filled: false,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        ),
      ),
    );
  }
}
