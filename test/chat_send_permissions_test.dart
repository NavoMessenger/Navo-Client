import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_send_permissions.dart';

void main() {
  test('message permissions remain independent', () {
    final permissions = ChatSendPermissions.fromTd({
      'can_send_basic_messages': false,
      'can_send_audios': true,
      'can_send_documents': false,
      'can_send_photos': true,
      'can_send_videos': false,
      'can_send_video_notes': false,
      'can_send_voice_notes': true,
      'can_send_polls': false,
      'can_send_other_messages': true,
      'can_add_link_previews': false,
    });

    expect(permissions.basicMessages, isFalse);
    expect(permissions.audios, isTrue);
    expect(permissions.photos, isTrue);
    expect(permissions.voiceNotes, isTrue);
    expect(permissions.otherMessages, isTrue);
    expect(permissions.documents, isFalse);
    expect(permissions.polls, isFalse);
    expect(permissions.any, isTrue);
  });

  test('partial updates preserve the previous capability values', () {
    const previous = ChatSendPermissions(
      basicMessages: false,
      audios: true,
      documents: false,
      photos: true,
      videos: false,
      videoNotes: false,
      voiceNotes: true,
      polls: false,
      otherMessages: true,
      linkPreviews: false,
    );
    final permissions = ChatSendPermissions.fromTd({
      'can_send_photos': false,
    }, fallback: previous);

    expect(permissions.photos, isFalse);
    expect(permissions.audios, isTrue);
    expect(permissions.voiceNotes, isTrue);
    expect(permissions.otherMessages, isTrue);
    expect(permissions.basicMessages, isFalse);
  });

  test('message content types use their TDLib permission family', () {
    const permissions = ChatSendPermissions(
      basicMessages: false,
      audios: false,
      documents: false,
      photos: false,
      videos: false,
      videoNotes: false,
      voiceNotes: false,
      polls: true,
      otherMessages: true,
      linkPreviews: false,
    );

    expect(permissions.allowsContentType('messageText'), isFalse);
    expect(permissions.allowsContentType('messageLocation'), isFalse);
    expect(permissions.allowsContentType('messagePoll'), isTrue);
    expect(permissions.allowsContentType('messageChecklist'), isTrue);
    expect(permissions.allowsContentType('messageSticker'), isTrue);
    expect(permissions.allowsContentType('messageAnimation'), isTrue);
  });
}
