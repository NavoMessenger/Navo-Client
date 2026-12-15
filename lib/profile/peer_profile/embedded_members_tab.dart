//
//  embedded_members_tab.dart
//
//  Members list embedded inside PeerProfileShell (reuses ChatMembersView data).
//

import 'package:flutter/material.dart';

import '../../chat/chat_members_view.dart';

/// Thin wrapper so profile shell can host the full members list without a
/// separate route chrome. [ChatMembersView] already owns paging / roles.
class EmbeddedMembersTab extends StatelessWidget {
  const EmbeddedMembersTab({
    super.key,
    required this.chatId,
    required this.title,
    this.canRestrictMembers = false,
    this.currentUserId,
    this.isChannel = false,
  });

  final int chatId;
  final String title;
  final bool canRestrictMembers;
  final int? currentUserId;
  final bool isChannel;

  @override
  Widget build(BuildContext context) {
    return ChatMembersView(
      key: ValueKey(chatId),
      chatId: chatId,
      title: title,
      canRestrictMembers: canRestrictMembers,
      currentUserId: currentUserId,
      isChannel: isChannel,
      embedded: true,
    );
  }
}
