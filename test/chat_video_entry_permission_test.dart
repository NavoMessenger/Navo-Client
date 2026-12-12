import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_info_view.dart';

void main() {
  test('profile call entry follows video chat management right', () {
    expect(canStartVideoChatForStatus(null), isFalse);
    expect(
      canStartVideoChatForStatus({'@type': 'chatMemberStatusMember'}),
      isFalse,
    );
    expect(
      canStartVideoChatForStatus({
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'can_manage_video_chats': false, 'can_change_info': true},
      }),
      isFalse,
    );
    expect(
      canStartVideoChatForStatus({
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'can_manage_video_chats': true},
      }),
      isTrue,
    );
    expect(
      canStartVideoChatForStatus({'@type': 'chatMemberStatusCreator'}),
      isTrue,
    );
  });
}
