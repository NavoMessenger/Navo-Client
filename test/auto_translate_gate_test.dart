import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/auto_translate_gate.dart';

void main() {
  group('shouldAutoTranslateText', () {
    test('skips short texts', () {
      expect(shouldAutoTranslateText('OK', 'zh-Hans'), isFalse);
      expect(shouldAutoTranslateText('谢谢', 'en'), isFalse);
    });

    test('zh target: latin-heavy text is foreign', () {
      const text =
          'This is a long English sentence that should clearly be translated '
          'into Chinese for the reader.';
      expect(shouldAutoTranslateText(text, 'zh-Hans'), isTrue);
      expect(shouldAutoTranslateText(text, 'zh'), isTrue);
    });

    test('zh target: Chinese text stays untranslated', () {
      const text = '这是一段比较长的中文消息，包含大量汉字，不应该被自动翻译成中文。';
      expect(shouldAutoTranslateText(text, 'zh-Hans'), isFalse);
    });

    test('en target: CJK text is foreign', () {
      const text = '这是一段比较长的中文消息，包含大量汉字，应该被翻译成英文显示。';
      expect(shouldAutoTranslateText(text, 'en'), isTrue);
    });

    test('en target: English text stays untranslated', () {
      const text =
          'This is a fairly long English sentence with many latin characters '
          'that should not be auto translated into English.';
      expect(shouldAutoTranslateText(text, 'en'), isFalse);
    });

    test('unknown target defaults to translating', () {
      const text =
          'This is a long sentence that will be translated for other targets.';
      expect(shouldAutoTranslateText(text, 'de'), isTrue);
    });
  });

  group('dominantScriptFamily', () {
    test('detects Chinese', () {
      expect(
        dominantScriptFamily('这是一段比较长的中文消息包含大量汉字'),
        'zh',
      );
    });

    test('detects Japanese kana', () {
      expect(
        dominantScriptFamily('これはかなり長い日本語のメッセージです'),
        'ja',
      );
    });

    test('detects Korean hangul', () {
      expect(
        dominantScriptFamily('이것은 꽤 긴 한국어 메시지입니다'),
        'ko',
      );
    });

    test('detects English', () {
      expect(
        dominantScriptFamily('This is a fairly long English sentence here'),
        'en',
      );
    });

    test('returns null for empty text', () {
      expect(dominantScriptFamily(''), isNull);
    });
  });
}
