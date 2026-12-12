import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navo/call/group/group_call_banner_state.dart';
import 'package:navo/auth/local_account_scope.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'unknown/empty ordinary calls hidden; scheduled, occupied and RTMP calls retained',
    () {
      bool visible(Map<String, dynamic>? call, bool? participants) =>
          shouldShowGroupCallBanner(
            callId: 88,
            hasParticipants: participants,
            call: call,
          );
      expect(visible(null, true), false);
      expect(visible({'is_active': true, 'participant_count': 0}, null), false);
      expect(
        visible({'is_active': true, 'participant_count': 5}, false),
        false,
      );
      expect(visible({'is_active': true, 'participant_count': 0}, true), true);
      expect(
        visible({'is_active': false, 'participant_count': 5}, true),
        false,
      );
      expect(
        visible({'is_active': false, 'scheduled_start_date': 1}, false),
        true,
      );
      expect(visible({'is_active': true, 'is_rtmp_stream': true}, false), true);
      expect(visible({'is_active': true, 'is_joined': true}, false), true);
    },
  );
  test(
    'concurrent closes persist both entries; isolated by stable account/chat/unique ID',
    () async {
      final first = GroupCallBannerDismissalStore();
      await Future.wait([
        first.dismiss(0, 50, 9999),
        first.dismiss(0, 51, 10000),
      ]);
      final restarted = GroupCallBannerDismissalStore();
      await restarted.load(0);
      expect(restarted.contains(0, 50, 9999), true);
      expect(restarted.contains(0, 51, 10000), true);
      expect(restarted.contains(0, 50, 10000), false);
      expect(restarted.contains(1, 50, 9999), false);
    },
  );
  test(
    'malformed records ignored and logout removes only the selected account',
    () async {
      SharedPreferences.setMockInitialValues({
        GroupCallBannerDismissalStore.key(0): [
          'invalid',
          '50:0',
          '50:abc',
          '50:9999',
        ],
      });
      final store = GroupCallBannerDismissalStore();
      await store.load(0);
      expect(store.contains(0, 50, 9999), true);
      await store.dismiss(1, 50, 9999);
      final prefs = await SharedPreferences.getInstance();
      await LocalAccountScope.forTesting(prefs, 0).clearSlot(0);
      final restarted = GroupCallBannerDismissalStore();
      await restarted.load(0);
      await restarted.load(1);
      expect(restarted.contains(0, 50, 9999), false);
      expect(restarted.contains(1, 50, 9999), true);
    },
  );
}
