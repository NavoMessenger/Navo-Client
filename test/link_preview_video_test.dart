import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test(
    'cached embedded videos retain their playback file and independent poster',
    () {
      final preview = TDParse.linkPreview({
        'url': 'https://example.com/post',
        'site_name': 'FxTwitter',
        'type': {
          '@type': 'linkPreviewTypeEmbeddedVideoPlayer',
          'url': 'https://example.com/embed',
          'width': 360,
          'height': 640,
          'duration': 4,
          'video': {
            'duration': 4,
            'width': 360,
            'height': 640,
            'video': {'id': 500, 'size': 1000},
          },
          'thumbnail': {
            'sizes': [
              {
                'width': 360,
                'height': 640,
                'photo': {'id': 501, 'size': 100},
              },
            ],
          },
        },
      })!;
      expect(preview.video?.id, 500);
      expect(preview.image?.id, 501);
      expect(preview.imageWidth, 360);
      expect(preview.imageHeight, 640);
      final message = ChatMessage(
        id: 7,
        isOutgoing: false,
        text: 'link',
        date: 1,
        linkPreview: preview,
      );
      expect(message.playbackVideo?.id, 500);
      expect(message.playbackThumbnail?.id, 501);
      expect(message.playbackDuration, 4);
      expect(message.video, isNull);
      expect(message.text, 'link');
    },
  );
  test(
    'message attachment wins over an incidental preview and keeps its dimensions',
    () {
      final message = ChatMessage(
        id: 8,
        isOutgoing: false,
        text: '',
        date: 1,
        video: TdFileRef(id: 1),
        imageWidth: 1920,
        imageHeight: 1080,
        linkPreview: MessageLinkPreview(
          url: '',
          displayUrl: '',
          siteName: '',
          title: '',
          description: '',
          video: TdFileRef(id: 2),
          imageWidth: 360,
        ),
      );
      expect(message.playbackVideo?.id, 1);
      expect(message.playbackWidth, 1920);
    },
  );
  test('HTML embed URL is not mistaken for a downloadable video file', () {
    final preview = TDParse.linkPreview({
      'url': 'https://example.com',
      'title': 'embed',
      'type': {
        '@type': 'linkPreviewTypeEmbeddedVideoPlayer',
        'url': 'https://example.com/embed',
        'width': 640,
        'height': 360,
      },
    })!;
    expect(preview.video, isNull);
  });
}
