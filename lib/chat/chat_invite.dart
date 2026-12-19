/// Only a public username can generate a promotional share link.
/// Invite tokens must stay on their original host, even when shared.
class ChatInvite {
  const ChatInvite.original(this.original) : username = null;

  ChatInvite.public(String name)
    : username = name,
      original = 'https://t.me/$name';

  final String original;
  final String? username;

  String get share =>
      username == null ? original : 'https://navo.social/$username';
}
