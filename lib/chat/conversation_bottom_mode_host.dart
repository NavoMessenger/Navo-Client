import 'package:flutter/material.dart';

/// Preserves one stable bottom-chrome extent while the conversation switches
/// between its composer, message-selection bar, and text-selection bar.
///
/// All children stay mounted and laid out so changing [index] cannot resize
/// the transcript merely because the active control happens to be shorter.
class ConversationBottomModeHost extends StatelessWidget {
  const ConversationBottomModeHost({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: index,
      alignment: Alignment.bottomCenter,
      children: [
        for (var i = 0; i < children.length; i++)
          TickerMode(
            enabled: i == index,
            child: ExcludeFocus(excluding: i != index, child: children[i]),
          ),
      ],
    );
  }
}
