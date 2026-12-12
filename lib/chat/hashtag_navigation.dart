//
//  hashtag_navigation.dart
//
//  Opens official-style hashtag / cashtag search (This Chat · My Messages ·
//  Public Posts).
//

import 'package:flutter/material.dart';

import '../app/navo_router.dart';
import 'hashtag_search_view.dart';

final _hashtagBody = RegExp(r'^[A-Za-z\d_]{2,}$');

/// Strips `#` / `$` and validates Telegram hashtag body characters.
String? normalizeHashtag(String raw) {
  var tag = raw.trim();
  if (tag.startsWith('#') || tag.startsWith(r'$')) {
    tag = tag.substring(1);
  }
  if (tag.isEmpty || !_hashtagBody.hasMatch(tag)) return null;
  return tag;
}

String hashtagQuery(String raw) {
  final tag = normalizeHashtag(raw);
  if (tag == null) return raw.trim();
  return raw.trim().startsWith(r'$') ? '\$$tag' : '#$tag';
}

Future<void> openHashtagSearch(
  BuildContext context, {
  required String rawTag,
  int? chatId,
  String chatTitle = '',
  void Function(int chatId, String title, int? messageId)? onOpenChat,
}) {
  final query = hashtagQuery(rawTag);
  final page = HashtagSearchView(
    initialQuery: query,
    chatId: chatId,
    chatTitle: chatTitle,
    showBackButton: true,
    onOpenChat: onOpenChat,
  );
  return NavoRouter.pushPage<void>(context, page);
}

bool isHashtagEntityType(String? type) {
  return type == 'textEntityTypeHashtag' || type == 'textEntityTypeCashtag';
}
