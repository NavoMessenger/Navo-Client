import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('raw GIFs cannot bypass shared frame ownership through Image.file', () {
    final source = File(
      'lib/chat/shared_video_animation_view.dart',
    ).readAsStringSync();
    expect(source, isNot(contains('Image.file(')));
    expect(source, isNot(contains('_flutterGifPath')));
    expect(source, contains('SharedVideoAnimationRepository.shared.acquire('));
  });
  test('GIF candidates use the coordinated inline media path', () {
    final source = File('lib/chat/gif_thumb_view.dart').readAsStringSync();
    expect(source, isNot(contains('VideoPlayerController')));
    expect(source, contains('InlineAnimationView'));
    expect(source, contains('MediaSessionOwner.chatPreview'));
    expect(source, contains('final bool active'));
    expect(source, contains('class GifThumbView extends StatelessWidget'));
  });

  test('chat GIF bubbles cap native texture size to the visible media box', () {
    final source = File('lib/chat/message_bubble.dart').readAsStringSync();
    expect(source, contains('mediaPreviewTextureBudget('));
    expect(source, contains('textureBudget: textureBudget'));
    expect(source, contains('playbackMode: AnimationPlaybackMode.loop'));
    expect(source, contains('fallbackWidget: message.image != null'));
    final shared = File(
      'lib/chat/shared_video_animation_view.dart',
    ).readAsStringSync();
    expect(
      shared,
      contains('widget.fallbackWidget ?? const SizedBox.expand()'),
    );
    expect(
      shared,
      contains(
        'if (_failed || lease == null || image == null) {\n      return _fallback();',
      ),
    );
    expect(shared, contains('child: SharedAnimationFrameImage('));
  });

  test('copied video frames preserve and propagate their actual shape', () {
    final nativeSource = File(
      'packages/fvp/lib/src/callbacks.cpp',
    ).readAsStringSync();
    final playerSource = File(
      'packages/fvp/lib/src/player.dart',
    ).readAsStringSync();
    final repositorySource = File(
      'lib/media/shared_video_animation_repository.dart',
    ).readAsStringSync();

    expect(nativeSource, contains('sourceWidth * scale'));
    expect(nativeSource, contains('sourceHeight * scale'));
    expect(nativeSource, contains('&actualWidth, &actualHeight'));
    expect(playerSource, contains('final class CopiedVideoFrame'));
    expect(repositorySource, contains('width: frame.width'));
    expect(repositorySource, contains('height: frame.height'));
  });

  test('candidate scrolling never disables all visible animations', () {
    final source = File(
      'lib/chat/composer_media_picker.dart',
    ).readAsStringSync();
    final scrollHandler = source.substring(
      source.indexOf('void _markCandidateScroll()'),
      source.indexOf('void _scheduleCandidateResume()'),
    );
    final resumeHandler = source.substring(
      source.indexOf('void _scheduleCandidateResume()'),
      source.indexOf('void _trimCandidateResources()'),
    );
    expect(scrollHandler, isNot(contains('setEnabled(false)')));
    expect(resumeHandler, isNot(contains('waitForNativeReleaseDrain')));
    expect(resumeHandler, contains('setEnabled(true)'));
  });

  test('inline GIF views do not subscribe to global lease broadcasts', () {
    final viewSource = File(
      'lib/chat/inline_animation_view.dart',
    ).readAsStringSync();
    final repositorySource = File(
      'lib/media/shared_video_animation_repository.dart',
    ).readAsStringSync();
    expect(
      viewSource,
      isNot(contains('AnimationPlaybackScheduler.shared.addListener')),
    );
    expect(viewSource, contains('SharedVideoAnimationView'));
    expect(viewSource, contains('SharedAnimationFormat.mpeg4'));
    expect(viewSource, isNot(contains('format: SharedAnimationFormat.gif')));
    expect(repositorySource, contains('inactiveGrace'));
    expect(repositorySource, contains('targetWorkerCount'));
    expect(repositorySource, contains('player?.dispose()'));
    expect(repositorySource, isNot(contains('VideoPlayerController')));
  });
}
