import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/video_resume_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('resume positions are isolated by account', () async {
    final first = VideoResumeStore(
      const VideoResumeIdentity(
        accountSlot: 0,
        fileId: 9,
        sourceChatId: 42,
        messageId: 7,
      ),
    );
    final second = VideoResumeStore(
      const VideoResumeIdentity(
        accountSlot: 1,
        fileId: 9,
        sourceChatId: 42,
        messageId: 7,
      ),
    );

    await first.save(const Duration(seconds: 35), const Duration(minutes: 3));

    expect(
      await first.load(const Duration(minutes: 3)),
      const Duration(seconds: 35),
    );
    expect(await second.load(const Duration(minutes: 3)), Duration.zero);
  });

  test('legacy unscoped position migrates on first use', () async {
    const identity = VideoResumeIdentity(
      accountSlot: 2,
      fileId: 9,
      sourceChatId: 42,
      messageId: 7,
    );
    SharedPreferences.setMockInitialValues(<String, Object>{
      identity.legacyKey: 24000,
    });

    final store = VideoResumeStore(identity);
    expect(
      await store.load(const Duration(minutes: 2)),
      const Duration(seconds: 24),
    );

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(identity.key), 24000);
    expect(prefs.containsKey(identity.legacyKey), isFalse);
  });

  test('positions near the beginning or end are cleared', () async {
    const identity = VideoResumeIdentity(accountSlot: 0, fileId: 12);
    final store = VideoResumeStore(identity);

    await store.save(const Duration(seconds: 2), const Duration(minutes: 1));
    expect(await store.load(const Duration(minutes: 1)), Duration.zero);

    await store.save(const Duration(seconds: 30), const Duration(minutes: 1));
    expect(
      await store.load(const Duration(minutes: 1)),
      const Duration(seconds: 30),
    );

    await store.save(const Duration(seconds: 55), const Duration(minutes: 1));
    expect(await store.load(const Duration(minutes: 1)), Duration.zero);
  });
}
