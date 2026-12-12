import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/android_notification_channels.dart';
import 'package:navo/notifications/notification_controller.dart';

void main() {
  test('Android sound follows each channel configured by the system', () {
    const channels = [
      AndroidNotificationChannel(
        'messages',
        'Messages',
        importance: Importance.defaultImportance,
      ),
      AndroidNotificationChannel(
        'push_generic',
        'Background',
        playSound: false,
      ),
      AndroidNotificationChannel('muted', 'Muted', importance: Importance.low),
    ];
    expect(
      androidChannelSoundEnabled(channels, androidMessageChannel.id),
      isTrue,
    );
    expect(
      androidChannelSoundEnabled(channels, androidBackgroundMessageChannel.id),
      isFalse,
    );
    expect(androidChannelSoundEnabled(channels, 'muted'), isFalse);
    expect(androidChannelSoundEnabled(channels, 'missing'), isNull);
    expect(androidChannelSoundEnabled(null, androidMessageChannel.id), isNull);
  });

  test(
    'muted messages and detail replacements use a silent Android channel',
    () {
      expect(
        notificationAndroidChannel(
          soundId: -1,
          isSilentMessage: false,
          isReplacement: false,
        ),
        'messages',
      );
      expect(
        notificationAndroidChannel(
          soundId: 0,
          isSilentMessage: false,
          isReplacement: false,
        ),
        'messages_silent',
      );
      expect(
        notificationAndroidChannel(
          soundId: -1,
          isSilentMessage: true,
          isReplacement: false,
        ),
        'messages_silent',
      );
      expect(
        notificationAndroidChannel(
          soundId: -1,
          isSilentMessage: false,
          isReplacement: true,
        ),
        'messages_silent',
      );
    },
  );
  test(
    'TDLib notification sound ids and replacements are interpreted once',
    () {
      expect(
        notificationShouldPlaySound(
          soundId: -1,
          isSilentMessage: false,
          isReplacement: false,
        ),
        isTrue,
      );
      expect(
        notificationShouldPlaySound(
          soundId: 42,
          isSilentMessage: false,
          isReplacement: false,
        ),
        isTrue,
      );
      expect(
        notificationShouldPlaySound(
          soundId: 0,
          isSilentMessage: false,
          isReplacement: false,
        ),
        isFalse,
      );
      expect(
        notificationShouldPlaySound(
          soundId: -1,
          isSilentMessage: true,
          isReplacement: false,
        ),
        isFalse,
      );
      expect(
        notificationShouldPlaySound(
          soundId: -1,
          isSilentMessage: false,
          isReplacement: true,
        ),
        isFalse,
      );
    },
  );
}
