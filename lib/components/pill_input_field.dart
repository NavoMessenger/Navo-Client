//
//  pill_input_field.dart
//
//  Shared sign-in field with optional render-time password masking.
//  Extracted from login so settings (two-step verification) can reuse it.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'navo_feedback.dart';
import '../l10n/app_localizations.dart';
import 'app_icons.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/components/navo_glass_components.dart';

/// Masks text with dots at render time so the field stays a plain text input.
/// [TextField.obscureText] forces a password input type that some Chinese /
/// ColorOS IMEs render as a numeric keypad.
class ObscuringController extends TextEditingController {
  bool reveal = false;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (reveal) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return TextSpan(style: style, text: '•' * value.text.length);
  }
}

/// A pill-shaped reference text field with a leading glyph. Secure fields get a
/// plain text keyboard and a show/hide eye toggle — Telegram 2-step passwords
/// are NOT numeric.
class PillInputField extends StatefulWidget {
  const PillInputField({
    super.key,
    required this.systemImage,
    required this.placeholder,
    required this.controller,
    this.secure = false,
    this.keyboardType,
    this.inputFormatters,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.autofocus = false,
    this.textInputAction,
  });

  final IconData systemImage;
  final String placeholder;
  final TextEditingController controller;
  final bool secure;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;
  final TextInputAction? textInputAction;

  @override
  State<PillInputField> createState() => _PillInputFieldState();
}

class _PillInputFieldState extends State<PillInputField> {
  late bool _obscure = widget.secure;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final maskCtrl = widget.controller is ObscuringController
        ? widget.controller as ObscuringController
        : null;
    maskCtrl?.reveal = !_obscure;
    return NavoFieldOutline(
      child: glassSurface(
        semantic: GlassSemantic.control,
        blur: GlassBlur.regular,
        height: (MediaQuery.textScalerOf(context).scale(16) + 24).clamp(
          50,
          double.infinity,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Icon(
                widget.systemImage,
                size: 20,
                color: context.colors.action,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: ValueKey<Object?>((
                  widget.placeholder,
                  widget.secure,
                  widget.keyboardType,
                )),
                controller: widget.controller,
                focusNode: widget.focusNode,
                autofocus: widget.autofocus,
                textInputAction: widget.textInputAction,
                obscureText: maskCtrl == null && _obscure,
                keyboardType:
                    widget.keyboardType ??
                    (widget.secure ? TextInputType.text : null),
                inputFormatters: widget.inputFormatters,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                autocorrect: false,
                enableSuggestions: false,
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: AppTextSize.bodyLarge,
                ),
                decoration: InputDecoration(
                  hintText: widget.placeholder,
                  border: InputBorder.none,
                  isCollapsed: true,
                ),
              ),
            ),
            if (widget.secure)
              NavoGlassIconButton(
                tooltip: AppStrings.t(
                  _obscure
                      ? AppStringKeys.showPassword
                      : AppStringKeys.hidePassword,
                ),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Padding(
                  padding: EdgeInsets.zero,
                  child: Icon(
                    _obscure
                        ? HeroAppIcons.eyeSlash.data
                        : HeroAppIcons.eye.data,
                    size: 20,
                    color: c.textTertiary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
