import '../tdlib/json_helpers.dart';
import 'navo_links.dart';

/// Display, copy and share the same URL. Only public usernames generate
/// Navo links. Never rewrite an existing invitation or its access token.
class ChatInvite {
  static const publicPrefix = '${NavoLinks.host}/';

  const ChatInvite.original(this.url) : isPublic = false;

  const ChatInvite.public(String username)
    : url = 'https://$publicPrefix$username',
      isPublic = true;

  /// TDLib exposes an invite object, while older cached snapshots can
  /// contain just its URL. Never normalize a private token.
  static String? originalUrl(Map<String, dynamic>? info) =>
      info?.obj('invite_link')?.str('invite_link') ?? info?.str('invite_link');

  String get display => isPublic ? url.substring('https://'.length) : url;

  final String url;
  final bool isPublic;
}
