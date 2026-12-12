//
//  message_delivery_ticks.dart
//
//  Shared outgoing delivery ticks (sending / delivered / read) used by message
//  bubbles and the chat-list preview row.
//

import 'package:flutter/material.dart';

import '../components/app_icons.dart';

/// Outgoing message delivery indicator: clock / ✓ / ✓✓ / failed.
class MessageDeliveryTicks extends StatelessWidget {
  const MessageDeliveryTicks({
    super.key,
    required this.color,
    this.isSending = false,
    this.isFailed = false,
    this.isRead = false,
    this.size = 13,
  });

  final Color color;
  final bool isSending;
  final bool isFailed;
  final bool isRead;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (isFailed) {
      return AppIcon(
        HeroAppIcons.circleXmark,
        size: size,
        color: const Color(0xFFFF5A5A),
      );
    }
    if (isSending) {
      return AppIcon(HeroAppIcons.clock, size: size - 1, color: color);
    }
    if (isRead) {
      return SizedBox(
        width: size + 3,
        height: size - 1,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: -1,
              child: Icon(HeroAppIcons.check.data, size: size, color: color),
            ),
            Positioned(
              left: 4,
              top: -1,
              child: Icon(HeroAppIcons.check.data, size: size, color: color),
            ),
          ],
        ),
      );
    }
    return Icon(HeroAppIcons.check.data, size: size, color: color);
  }
}
