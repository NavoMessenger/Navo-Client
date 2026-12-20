import 'package:flutter/material.dart';
import 'dart:math' as math;
import '../components/app_icons.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import '../theme/navo_motion.dart';
import '../tdlib/td_models.dart';
import 'message_delivery_ticks.dart';
import 'package:provider/provider.dart';
import '../theme/theme_controller.dart';

class MessageTypographyScope extends StatelessWidget {
  const MessageTypographyScope({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (context
            .dependOnInheritedWidgetOfExactType<_MessageTypographyApplied>() !=
        null)
      return child;
    final media = MediaQuery.of(context);
    final factor = context.watch<ThemeController>().chatFontScale;
    return _MessageTypographyApplied(
      child: MediaQuery(
        data: media.copyWith(
          textScaler: _MessageTextScaler(media.textScaler, factor),
        ),
        child: child,
      ),
    );
  }
}

class _MessageTypographyApplied extends InheritedWidget {
  const _MessageTypographyApplied({required super.child});
  @override
  bool updateShouldNotify(_MessageTypographyApplied oldWidget) => false;
}

class _MessageTextScaler extends TextScaler {
  const _MessageTextScaler(this.system, this.factor);
  final TextScaler system;
  final double factor;
  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;
  @override
  double get textScaleFactor => scale(1);
  @override
  bool operator ==(Object other) =>
      other is _MessageTextScaler &&
      other.system == system &&
      other.factor == factor;
  @override
  int get hashCode => Object.hash(system, factor);
}

/// Android reference: DrKLO/Telegram 62b56a07, ChatMessageCell / Theme.
/// Logical pixel tokens, scaled exactly once by the text scaler of the host.
abstract final class MessagePresentationStyle {
  static const bodySize = AppTextSize.bodyLarge;
  static const metaSize = AppTextSize.caption;
  static const contentPadding = EdgeInsets.symmetric(
    horizontal: 11,
    vertical: 8,
  );
  static TextStyle body(Color color, {double fontSize = bodySize}) =>
      AppTextStyle.body(color).copyWith(fontSize: fontSize, height: 1.25);
  static TextStyle code(
    BuildContext context,
    TextStyle base, {
    bool listen = true,
  }) {
    final theme = Provider.of<ThemeController?>(context, listen: listen);
    return theme?.codeTextStyle(base) ??
        AppMonospaceFontChoice.system.applyTextStyle(base);
  }

  static TextStyle auxiliary(
    Color color, {
    FontWeight weight = FontWeight.normal,
  }) => AppTextStyle.footnote(
    color,
  ).copyWith(fontSize: AppTextSize.callout, height: 1.22, fontWeight: weight);
  static TextStyle meta(Color color, {FontWeight weight = FontWeight.w500}) =>
      AppTextStyle.tiny(
        color,
      ).copyWith(fontSize: metaSize, height: 1.1, fontWeight: weight);
}

@immutable
class MessageMetaSnapshot {
  const MessageMetaSnapshot({
    required this.id,
    required this.date,
    required this.viewCount,
    required this.isEdited,
    required this.isSending,
    required this.isFailed,
    this.senderTitle,
  });
  factory MessageMetaSnapshot.fromMessage(ChatMessage m) => MessageMetaSnapshot(
    id: m.id,
    date: m.date,
    viewCount: m.viewCount,
    isEdited: m.isEdited,
    isSending: m.isSending,
    isFailed: m.isFailed,
    senderTitle: m.senderTitle,
  );
  final int id, date, viewCount;
  final bool isEdited, isSending, isFailed;
  final String? senderTitle;
}

/// One metadata renderer for text, captions, reactions, and media overlays.
class MessageMeta extends StatelessWidget {
  const MessageMeta({
    super.key,
    required this.message,
    required this.outgoing,
    required this.color,
    required this.isRead,
    this.isChannel = false,
    this.maxWidth = 220,
    this.compactSignature = false,
    this.animateEdit = false,
  });
  final MessageMetaSnapshot message;
  final bool outgoing, isRead, isChannel;
  final Color color;
  final double maxWidth;
  final bool compactSignature;
  final bool animateEdit;
  @override
  Widget build(BuildContext context) {
    final time = DateText.bubbleLabel(message.date);
    final views = message.viewCount;
    // Channel post author signatures live in senderTitle; groups use that field
    // for admin custom titles (shown via RoleTag), so only render here for
    // channels.
    final signature = isChannel ? message.senderTitle?.trim() : null;
    final hasSignature = signature != null && signature.isNotEmpty;
    // ConstrainedBox (not Flexible): meta sits in a MainAxisSize.min Row so
    // Flexible would have no bounded flex extent and can inflate bubble width.
    return Wrap(
      key: ValueKey('message-meta-${message.id}'),
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (hasSignature) ...[
          Padding(
            padding: EdgeInsetsDirectional.only(end: compactSignature ? 0 : 6),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: compactSignature
                    ? math.min(100, math.max(0, maxWidth * 0.35))
                    : maxWidth,
              ),
              child: Text(
                signature,
                maxLines: compactSignature ? 1 : null,
                overflow: compactSignature ? TextOverflow.ellipsis : null,
                softWrap: !compactSignature,
                style: MessagePresentationStyle.meta(
                  color,
                  weight: AppTextWeight.medium,
                ).copyWith(height: 1.15),
              ),
            ),
          ),
          if (compactSignature &&
              (views > 0 || message.isEdited || time.isNotEmpty))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '·',
                style: MessagePresentationStyle.meta(
                  color.withValues(alpha: 0.7),
                ).copyWith(height: 1.1),
              ),
            ),
        ],
        if (views > 0) ...[
          Icon(HeroAppIcons.eye.data, size: 12, color: color),
          const SizedBox(width: 2),
          Text(
            _compactViewCount(views),
            style: MessagePresentationStyle.meta(
              color,
              weight: AppTextWeight.medium,
            ).copyWith(height: 1.1),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '·',
              style: MessagePresentationStyle.meta(
                color.withValues(alpha: 0.7),
              ).copyWith(height: 1.1),
            ),
          ),
        ],
        if (message.isEdited) ...[
          MotionCue(
            initial: animateEdit,
            child: Icon(HeroAppIcons.pen.data, size: 11, color: color),
          ),
          const SizedBox(width: 3),
        ],
        if (time.isNotEmpty)
          Text(
            time,
            style: MessagePresentationStyle.meta(
              color,
              weight: AppTextWeight.medium,
            ).copyWith(height: 1.1),
          ),
        if (outgoing) ...[
          const SizedBox(width: 3),
          MessageDeliveryTicks(
            color: color,
            isSending: message.isSending,
            isFailed: message.isFailed,
            isRead: isRead,
          ),
        ],
      ],
    );
  }

  static String _compactViewCount(int count) {
    if (count < 1000) return '$count';
    if (count < 10000) {
      final v = count / 1000;
      final text = v.toStringAsFixed(1);
      return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}K';
    }
    if (count < 1000000) return '${count ~/ 1000}K';
    final v = count / 1000000;
    final text = v.toStringAsFixed(1);
    return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}M';
  }
}
