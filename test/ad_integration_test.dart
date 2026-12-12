//
//  ad_integration_test.dart
//
//  Guards the AdMob integration gating logic: long-video pre-roll predicate
//  and the bot chat-top banner gate (with pinned-message exclusion). Client
//  frequency limits are intentionally absent — AdMob backend controls them.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ads/bot_chat_banner.dart';
import 'package:navo/ads/video_interstitial_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('isLongVideo', () {
    test('>= 3 minutes is long; unknown is never long', () {
      expect(isLongVideo(const Duration(minutes: 3)), isTrue);
      expect(isLongVideo(const Duration(minutes: 10)), isTrue);
      expect(isLongVideo(const Duration(minutes: 2, seconds: 59)), isFalse);
      expect(isLongVideo(null), isFalse);
    });
  });

  group('shouldShowBotChatBanner', () {
    test('MAU threshold, exclusions and pinned messages', () {
      expect(
        shouldShowBotChatBanner(
          isBot: true,
          botActiveUserCount: 1001,
          isSecretChat: false,
          isSavedMessages: false,
          hasPinnedMessages: false,
        ),
        isTrue,
      );
      expect(
        shouldShowBotChatBanner(
          isBot: true,
          botActiveUserCount: 1000,
          isSecretChat: false,
          isSavedMessages: false,
          hasPinnedMessages: false,
        ),
        isFalse,
      );
      expect(
        shouldShowBotChatBanner(
          isBot: true,
          botActiveUserCount: 50000,
          isSecretChat: true,
          isSavedMessages: false,
          hasPinnedMessages: false,
        ),
        isFalse,
      );
      expect(
        shouldShowBotChatBanner(
          isBot: true,
          botActiveUserCount: 50000,
          isSecretChat: false,
          isSavedMessages: true,
          hasPinnedMessages: false,
        ),
        isFalse,
      );
      expect(
        shouldShowBotChatBanner(
          isBot: false,
          botActiveUserCount: 50000,
          isSecretChat: false,
          isSavedMessages: false,
          hasPinnedMessages: false,
        ),
        isFalse,
      );
      // 聊天框有置顶消息时不显示 banner。
      expect(
        shouldShowBotChatBanner(
          isBot: true,
          botActiveUserCount: 50000,
          isSecretChat: false,
          isSavedMessages: false,
          hasPinnedMessages: true,
        ),
        isFalse,
      );
    });
  });

  group('shouldRenderBotChatBanner', () {
    test('occupies space only after a creative has loaded', () {
      expect(
        shouldRenderBotChatBanner(dismissed: false, hasLoadedAd: false),
        isFalse,
      );
      expect(
        shouldRenderBotChatBanner(dismissed: false, hasLoadedAd: true),
        isTrue,
      );
      expect(
        shouldRenderBotChatBanner(dismissed: true, hasLoadedAd: true),
        isFalse,
      );
    });
  });
}
