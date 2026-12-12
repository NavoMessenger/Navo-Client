import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/briefing/briefing_result.dart';
import 'package:navo/ai/drafts/drafts_api.dart';

void main() {
  group('BriefingResult.parse', () {
    test('parses three sections', () {
      const raw = '''
Headline: Kickoff moved to Friday
For you:
- Confirm venue by Thu
FYI:
- Deck shared in files
Skip:
- Memes in thread
''';
      final r = BriefingResult.parse(raw, unreadCount: 12);
      expect(r.headline, contains('Friday'));
      expect(r.forYou.first, contains('venue'));
      expect(r.fyi.first, contains('Deck'));
      expect(r.skip.first, contains('Memes'));
      expect(r.unreadCount, 12);
    });
  });

  group('DraftsApi.parse', () {
    test('parses three tones', () {
      const raw = '''
Formal: Thank you for the update; we will review shortly.
Concise: Got it, reviewing.
Friendly: Thanks! Looking now 🙌
''';
      final b = DraftsApi.parse(raw);
      expect(b.formal, startsWith('Thank you'));
      expect(b.concise, startsWith('Got it'));
      expect(b.friendly, startsWith('Thanks'));
    });
  });
}
