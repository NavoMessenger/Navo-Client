import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/media_session_coordinator.dart';

void main() {
  group('MediaSessionCoordinator decoder policy', () {
    test('Android keeps AMediaCodec ahead of software fallback', () {
      expect(
        MediaSessionCoordinator.hardwareDecodersFor(TargetPlatform.android),
        const ['AMediaCodec', 'FFmpeg:threads=4', 'dav1d:threads=4'],
      );
    });

    test('Apple and Windows use their native hardware backends first', () {
      expect(
        MediaSessionCoordinator.hardwareDecodersFor(TargetPlatform.iOS).first,
        'VT',
      );
      expect(
        MediaSessionCoordinator.hardwareDecodersFor(TargetPlatform.macOS),
        const ['VT', 'FFmpeg:threads=4', 'dav1d:threads=4'],
      );
      expect(
        MediaSessionCoordinator.hardwareDecodersFor(
          TargetPlatform.windows,
        ).take(3),
        const ['MFT:d3d=11', 'D3D11', 'DXVA'],
      );
    });
  });

  test('stream buffer budgets only shorten known high-bitrate media', () {
    int maximum(int size) => mediaStreamBufferMaximumMs(
      encodedSizeBytes: size,
      duration: const Duration(seconds: 60),
    );
    expect(maximum(0), 12000);
    expect(maximum(32 << 20), 12000);
    expect(maximum(160 << 20), 6000);
    expect(maximum(512 << 20), 4000);
  });

  group('inline preview texture budget', () {
    test('uses physical row size while it remains below the cap', () {
      final size = mediaPreviewTextureBudget(
        logicalWidth: 240,
        logicalHeight: 160,
        devicePixelRatio: 2,
      );
      expect(size.width, 480);
      expect(size.height, 320);
    });

    test('caps large/high-DPI posters without changing aspect ratio', () {
      final size = mediaPreviewTextureBudget(
        logicalWidth: 400,
        logicalHeight: 300,
        devicePixelRatio: 4,
      );
      expect(size.width, lessThanOrEqualTo(720));
      expect(size.height, lessThanOrEqualTo(720));
      expect(size.width * size.height, lessThanOrEqualTo(720 * 720));
      expect(size.width / size.height, closeTo(4 / 3, 0.01));
    });
  });

  group('background release ordering', () {
    test('user-facing players wait for native teardown before replacement', () {
      expect(
        mediaOwnerRequiresNativeReleaseDrain(MediaSessionOwner.fullscreen),
        isTrue,
      );
      expect(
        mediaOwnerRequiresNativeReleaseDrain(MediaSessionOwner.userInitiated),
        isTrue,
      );
      expect(
        mediaOwnerRequiresNativeReleaseDrain(MediaSessionOwner.inlineChat),
        isFalse,
      );
      expect(
        mediaOwnerRequiresNativeReleaseDrain(MediaSessionOwner.chatSticker),
        isFalse,
      );
    });

    test('mounted consumers detach before controller disposal starts', () {
      final source = File(
        'lib/media/media_session_coordinator.dart',
      ).readAsStringSync();
      final releaseBody = source.substring(
        source.indexOf('Future<void> _releaseOnce()'),
        source.indexOf('/// Explicit ownership name'),
      );
      expect(releaseBody, contains('waitForUiDetach: hadMountedConsumer'));
      expect(
        releaseBody.indexOf('listener();'),
        lessThan(releaseBody.indexOf('_coordinator.disposeController(')),
      );
    });

    test('outgoing video poster observes global release and recovery', () {
      final source = File('lib/chat/message_bubble.dart').readAsStringSync();
      final poster = source.substring(
        source.indexOf('class _OutgoingVideoPosterState'),
        source.indexOf('/// Static map preview'),
      );
      expect(poster, contains('addReleaseListener(_onSessionReleased)'));
      expect(poster, contains('session.isReleased'));
      expect(
        poster,
        contains('ResourceRecoveryCoordinator.shared.onRecovered'),
      );
    });
  });
}
