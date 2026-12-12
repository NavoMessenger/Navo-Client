import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/full_image_viewer.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  ChatMessage photo({
    required int id,
    required int fileId,
    required int albumId,
  }) => ChatMessage(
    id: id,
    chatId: 42,
    isOutgoing: false,
    text: '',
    date: 1,
    contentType: 'messagePhoto',
    image: TdFileRef(id: fileId),
    mediaAlbumId: albumId,
  );

  test('desktop media forwards every member of the current album', () {
    final first = photo(id: 10, fileId: 100, albumId: 7);
    final second = photo(id: 11, fileId: 101, albumId: 7);
    final separate = photo(id: 20, fileId: 200, albumId: 8);
    final viewer = FullImageViewer(
      items: [first.image!, second.image!, separate.image!],
      messages: [first, second, separate],
    );

    final request = viewer.desktopMediaRequest();

    expect(request.items[0].effectiveForwardMessageIds, [10, 11]);
    expect(request.items[1].effectiveForwardMessageIds, [10, 11]);
    expect(request.items[2].effectiveForwardMessageIds, [20]);
  });
}
