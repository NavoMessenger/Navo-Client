import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/full_image_viewer.dart';
import 'package:navo/tdlib/td_models.dart';

ChatMessage _message(
  int id, {
  required String contentType,
  TdFileRef? image,
  TdFileRef? video,
  MessageDocument? document,
}) => ChatMessage(
  id: id,
  chatId: 42,
  isOutgoing: false,
  text: '',
  date: id,
  contentType: contentType,
  image: image,
  video: video,
  document: document,
);

void main() {
  test(
    'rich photos share normal media sequence and select the exact embedded file',
    () {
      final rich = ChatMessage(
        id: 7,
        chatId: 42,
        date: 7,
        isOutgoing: false,
        text: 'Rich caption',
        contentType: 'messageRichMessage',
        richBlocks: [
          RichMessageBlock(photo: MediaAttachment(image: TdFileRef(id: 701))),
          const RichMessageBlock(text: 'between photos'),
          RichMessageBlock(photo: MediaAttachment(image: TdFileRef(id: 702))),
        ],
      );
      final photo = _message(
        1,
        contentType: 'messagePhoto',
        image: TdFileRef(id: 101),
      );
      final sequence = MediaViewerSequence.fromMessages(
        [photo, rich],
        selected: rich,
        selectedImage: rich.richBlocks.last.photo!.image,
      );
      expect(sequence.items.map((item) => item.id), [101, 701, 702]);
      expect(sequence.startIndex, 2);
      expect(sequence.messages, [photo, rich, rich]);
      expect(sequence.videos, [null, null, null]);
      expect(sequence.animations, [null, null, null]);
      final request = FullImageViewer(
        items: sequence.items,
        videos: sequence.videos,
        animations: sequence.animations,
        messages: sequence.messages,
        startIndex: sequence.startIndex,
      ).desktopMediaRequest();
      expect(request.items.map((item) => item.fileId), [101, 701, 702]);
      expect(request.startIndex, 2);
      expect(request.items.last.messageId, rich.id);
      expect(request.items.last.sourceChatId, rich.chatId);

      expect(
        rich.image,
        isNull,
      ); // Opening must not mutate the transcript model.
      final normal = MediaViewerSequence.fromMessages([
        photo,
        rich,
      ], selected: photo);
      expect(normal.startIndex, 0);
      expect(normal.items, hasLength(3));
    },
  );

  test('mixed viewer keeps videos with mini or no thumbnail', () {
    final photo = _message(
      1,
      contentType: 'messagePhoto',
      image: TdFileRef(id: 101),
    );
    final normalVideo = _message(
      2,
      contentType: 'messageVideo',
      image: TdFileRef(id: 102),
      video: TdFileRef(id: 202),
    );
    final miniOnlyVideo = _message(
      3,
      contentType: 'messageVideo',
      image: TdFileRef(id: 0, miniThumb: Uint8List.fromList([1, 2, 3])),
      video: TdFileRef(id: 203),
    );
    final noCoverVideo = _message(
      4,
      contentType: 'messageVideo',
      video: TdFileRef(id: 204),
    );
    final videoDocument = _message(
      5,
      contentType: 'messageDocument',
      document: MessageDocument(
        fileName: 'clip.mp4',
        size: 100,
        ext: 'MP4',
        file: TdFileRef(id: 205),
        mimeType: 'video/mp4',
      ),
    );
    final animation = _message(
      6,
      contentType: 'messageAnimation',
      image: TdFileRef(id: 106),
      video: TdFileRef(id: 206),
    );

    final sequence = MediaViewerSequence.fromMessages([
      photo,
      normalVideo,
      miniOnlyVideo,
      noCoverVideo,
      videoDocument,
      animation,
    ], selected: noCoverVideo);

    expect(sequence.items, hasLength(5));
    expect(sequence.videos, hasLength(5));
    expect(sequence.animations, hasLength(5));
    expect(sequence.messages, hasLength(5));
    expect(sequence.messages.map((message) => message?.id), [1, 2, 3, 4, 5]);
    expect(sequence.startIndex, 3);
    expect(sequence.items[3].id, 0);
    expect(sequence.videos[3]?.file.id, 204);
    expect(sequence.videos[4]?.file.id, 205);
  });

  test('start index uses message identity for repeated placeholder ids', () {
    final first = _message(
      11,
      contentType: 'messageVideo',
      video: TdFileRef(id: 301),
    );
    final second = _message(
      12,
      contentType: 'messageVideo',
      video: TdFileRef(id: 302),
    );

    final sequence = MediaViewerSequence.fromMessages([
      first,
      second,
    ], selected: second);

    expect(sequence.items.map((item) => item.id), [0, 0]);
    expect(sequence.startIndex, 1);
  });
}
