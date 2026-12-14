//
//  button_label_text.dart
//
//  Official Telegram inline / reply-keyboard button label: single-line,
//  centered, and when the text overflows the button it fades out at the trailing
//  edge — no ellipsis characters and no middle truncation (matches Android
//  BotButton: Text maxLines=1 + trailing-edge DST_OUT gradient).
//

import 'package:flutter/material.dart';

/// One-line centered button label with an official trailing-edge fade-out when
/// [text] does not fit [maxWidth].
class ButtonLabelText extends StatelessWidget {
  const ButtonLabelText(
    this.text, {
    super.key,
    required this.style,
    this.textAlign = TextAlign.center,
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;

  /// Official fade width (Android `dp(8)`).
  static const double fadeWidth = 8;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final scaler = MediaQuery.textScalerOf(context);
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )..layout();
        final overflow = maxWidth.isFinite && painter.width > maxWidth;
        painter.dispose();
        final rtl = Directionality.of(context) == TextDirection.rtl;

        final child = Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
          textAlign: textAlign,
          style: style,
        );
        if (!overflow) return child;
        return ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) {
              final width = bounds.width;
              if (width <= fadeWidth) {
                return const LinearGradient(
                  colors: [Colors.black, Colors.black],
                ).createShader(bounds);
              }
              final fadeStart = ((width - fadeWidth) / width).clamp(0.0, 1.0);
              return LinearGradient(
                begin: rtl ? Alignment.centerRight : Alignment.centerLeft,
                end: rtl ? Alignment.centerLeft : Alignment.centerRight,
                colors: const [Colors.black, Colors.black, Colors.transparent],
                stops: [0.0, fadeStart, 1.0],
              ).createShader(bounds);
            },
            child: child,
          ),
        );
      },
    );
  }
}
