import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/video_split_controller.dart';
import 'package:navo/tdlib/td_models.dart';

VideoSplitSession session(int id) {
  return VideoSplitSession(
    chatId: 100 + id,
    title: 'video $id',
    video: TdFileRef(id: id),
  );
}

void main() {
  setUp(() {
    VideoSplitController.instance.close();
    VideoPiPController.instance.close();
  });

  tearDown(() {
    VideoSplitController.instance.close();
    VideoPiPController.instance.close();
  });

  test('split handoff flag is set then cleared by close/play', () {
    final split = VideoSplitController.instance;
    expect(split.isHandingOff, isFalse);

    split.play(session(1));
    expect(split.isOpen, isTrue);

    split.beginHandoff();
    expect(split.isHandingOff, isTrue);

    split.close();
    expect(split.isOpen, isFalse);
    expect(split.isHandingOff, isFalse);

    split.play(session(2));
    expect(split.isHandingOff, isFalse);
  });

  test('pip handoff flag is set then cleared by close/play', () {
    final pip = VideoPiPController.instance;
    expect(pip.isHandingOff, isFalse);

    pip.play(session(1));
    expect(pip.isOpen, isTrue);

    pip.beginHandoff();
    expect(pip.isHandingOff, isTrue);

    pip.close();
    expect(pip.isOpen, isFalse);
    expect(pip.isHandingOff, isFalse);

    pip.play(session(2));
    expect(pip.isHandingOff, isFalse);
  });

  test('session retains the optional read-only message context', () {
    final message = ChatMessage(
      id: 9,
      isOutgoing: false,
      text: 'video caption',
      date: 1,
      senderName: 'Navo',
    );
    final withContext = VideoSplitSession(
      chatId: 109,
      title: 'source',
      video: TdFileRef(id: 9),
      messageContext: VideoMessageContext(
        message: message,
        chatTitle: 'source',
      ),
    );

    expect(withContext.messageContext?.message.id, 9);
    expect(withContext.messageContext?.chatTitle, 'source');
  });
}
