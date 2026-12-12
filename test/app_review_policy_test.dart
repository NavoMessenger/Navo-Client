import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_review_prompt.dart';

void main() {
  group('AppReviewPolicy.isEligible', () {
    const mature = Duration(days: 30);

    bool eligible({
      int sentCount = 20,
      bool alreadyRequested = false,
      int declineCount = 0,
      Duration sinceFirstLaunch = mature,
      Duration? sinceLastDecline,
    }) {
      return AppReviewPolicy.isEligible(
        sentCount: sentCount,
        alreadyRequested: alreadyRequested,
        declineCount: declineCount,
        sinceFirstLaunch: sinceFirstLaunch,
        sinceLastDecline: sinceLastDecline,
      );
    }

    test('requires at least 20 sent messages', () {
      expect(eligible(sentCount: 0), isFalse);
      expect(eligible(sentCount: 19), isFalse);
      expect(
        AppReviewPolicy.isEligible(
          sentCount: AppReviewPolicy.messageThreshold,
          alreadyRequested: false,
          declineCount: 0,
          sinceFirstLaunch: mature,
        ),
        isTrue,
      );
      expect(eligible(sentCount: 21), isTrue);
    });

    test('requires at least 3 days since first launch', () {
      expect(
        eligible(sinceFirstLaunch: const Duration(days: 2, hours: 23)),
        isFalse,
      );
      expect(eligible(sinceFirstLaunch: const Duration(days: 3)), isTrue);
    });

    test('decline cooldown blocks re-asking for 90 days', () {
      expect(eligible(sinceLastDecline: const Duration(days: 89)), isFalse);
      expect(eligible(sinceLastDecline: const Duration(days: 90)), isTrue);
      expect(eligible(sinceLastDecline: const Duration(days: 91)), isTrue);
    });

    test('no previous decline is not throttled', () {
      expect(
        AppReviewPolicy.isEligible(
          sentCount: 20,
          alreadyRequested: false,
          declineCount: 0,
          sinceFirstLaunch: mature,
        ),
        isTrue,
      );
    });

    test('already requested stops prompts', () {
      expect(eligible(alreadyRequested: true), isFalse);
    });

    test('max declines stops prompts', () {
      expect(eligible(declineCount: 1), isTrue);
      expect(eligible(declineCount: 2), isFalse);
      expect(eligible(declineCount: 3), isFalse);
    });
  });
}
