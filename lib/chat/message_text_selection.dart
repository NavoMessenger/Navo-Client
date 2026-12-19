import '../tdlib/td_models.dart';

/// The result of selecting a range in a message or caption.
class MessageTextSelection {
  const MessageTextSelection({required this.text, this.linkTargets = const []});

  final String text;
  final List<String> linkTargets;

  bool get hasText => text.trim().isNotEmpty;
  bool get hasLinks => linkTargets.isNotEmpty;
}

/// Converts a SelectableText range (UTF-16 offsets, as used by TDLib) into
/// visible text and the link targets covered by that range.
MessageTextSelection messageTextSelection(
  String text,
  List<MessageTextEntity> entities,
  int start,
  int end,
) {
  final safeStart = start.clamp(0, text.length).toInt();
  final safeEnd = end.clamp(safeStart, text.length).toInt();
  final selected = text.substring(safeStart, safeEnd).replaceAll('\uFFFC', '');
  final links = <String>[];
  for (final entity in entities) {
    if (!_isLinkEntity(entity) ||
        entity.end <= safeStart ||
        entity.offset >= safeEnd) {
      continue;
    }
    final target = _linkTarget(text, entity);
    if (target == null || target.isEmpty || links.contains(target)) continue;
    links.add(target);
  }
  // TelegramRichText also auto-links bare domains and URL-like strings when
  // TDLib does not provide an explicit entity.
  final autoLink = RegExp(
    r'(?:https?://|www\.|t\.me/|telegram\.me/|tg://)[^\s]+|(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}(?:/[^\s]*)?',
    caseSensitive: false,
  );
  for (final match in autoLink.allMatches(text)) {
    if (match.end <= safeStart || match.start >= safeEnd) continue;
    // A formatted link's label may itself look like a different URL.
    if (entities.any(
      (e) => _isLinkEntity(e) && e.offset < match.end && e.end > match.start,
    )) {
      continue;
    }
    final target = _normaliseWebUrl(match.group(0)!);
    if (!links.contains(target)) links.add(target);
  }
  return MessageTextSelection(text: selected, linkTargets: links);
}

bool _isLinkEntity(MessageTextEntity entity) {
  switch (entity.type) {
    case 'textEntityTypeTextUrl':
    case 'textEntityTypeUrl':
    case 'textEntityTypeMention':
    case 'textEntityTypeMentionName':
    case 'textEntityTypeEmailAddress':
    case 'textEntityTypePhoneNumber':
    case 'textEntityTypeBotCommand':
      return true;
    default:
      return false;
  }
}

String? _linkTarget(String text, MessageTextEntity entity) {
  final value = text.substring(
    entity.offset.clamp(0, text.length).toInt(),
    entity.end.clamp(entity.offset, text.length).toInt(),
  );
  switch (entity.type) {
    case 'textEntityTypeTextUrl':
      return entity.url;
    case 'textEntityTypeUrl':
      return _normaliseWebUrl(value);
    case 'textEntityTypeMention':
      return value.startsWith('@')
          ? 'https://t.me/${value.substring(1)}'
          : null;
    case 'textEntityTypeMentionName':
      return entity.userId == null ? null : 'tg://user?id=${entity.userId}';
    case 'textEntityTypeEmailAddress':
      return 'mailto:$value';
    case 'textEntityTypePhoneNumber':
      return 'tel:${value.replaceAll(RegExp(r'[^0-9+]'), '')}';
    case 'textEntityTypeBotCommand':
      return value;
    default:
      return null;
  }
}

String _normaliseWebUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.contains('://')) return trimmed;
  return 'https://$trimmed';
}
