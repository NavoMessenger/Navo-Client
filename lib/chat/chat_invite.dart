/// Display, copy and share the same URL. Only public usernames generate
/// Navo links. Never rewrite an existing invitation or its access token.
class ChatInvite {
  const ChatInvite.original(this.url) : isPublic = false;

  const ChatInvite.public(String username)
    : url = 'https://navo.social/$username',
      isPublic = true;

  final String url;
  final bool isPublic;
}
