import 'navo_links.dart';

/// Display, copy and share the same URL. Only public usernames generate
/// Navo links. Never rewrite an existing invitation or its access token.
class ChatInvite {
  static const publicPrefix = '${NavoLinks.host}/';

  const ChatInvite.original(this.url) : isPublic = false;

  const ChatInvite.public(String username)
    : url = 'https://$publicPrefix$username',
      isPublic = true;

  final String url;
  final bool isPublic;
}
