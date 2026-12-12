//
//  auto_translate_gate.dart
//
//  Lightweight script-based heuristic deciding whether a message should be
//  auto-translated into the target language. Avoids submitting same-language
//  messages to the translation service (saves requests and quota).
//

/// Minimum text length before auto-translate kicks in (avoids tiny replies
/// like "OK" / "谢谢" being translated).
const int autoTranslateMinLength = 12;

bool shouldAutoTranslateText(String text, String targetCode) {
  final trimmed = text.trim();
  if (trimmed.length < autoTranslateMinLength) return false;
  final target = targetCode.toLowerCase().split('-').first;
  switch (target) {
    case 'zh':
      // 目标中文：正文以拉丁字符为主（日韩文里也有大量汉字，按拉丁占比判定）视为外语。
      return latinRatio(trimmed) > 0.55;
    case 'en':
      // 目标英文：正文含较多 CJK 或谚文视为外语。
      return cjkRatio(trimmed) > 0.30 || hangulRatio(trimmed) > 0.30;
    default:
      return true;
  }
}

/// Detects the dominant script family so the "不翻译这些语言" skip list can be
/// applied without a real language detector. Returns 'zh' / 'ja' / 'ko' / 'en'
/// or null when the text is too mixed / short.
String? dominantScriptFamily(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final letters = trimmed
      .split('')
      .where(
        (ch) =>
            _isLatin(ch) ||
            _isCjk(ch) ||
            _isKana(ch) ||
            _isHangul(ch),
      )
      .toList();
  if (letters.isEmpty) return null;
  final counts = <String, int>{
    'latin': letters.where(_isLatin).length,
    'cjk': letters.where(_isCjk).length,
    'kana': letters.where(_isKana).length,
    'hangul': letters.where(_isHangul).length,
  };
  final total = letters.length;
  if (counts['kana']! / total > 0.45) return 'ja';
  if (counts['hangul']! / total > 0.45) return 'ko';
  if (counts['cjk']! / total > 0.45) return 'zh';
  if (counts['latin']! / total > 0.55) return 'en';
  return null;
}

double latinRatio(String text) {
  final letters = text.split('').where((ch) => !ch.trim().isEmpty);
  final total = letters.length;
  if (total == 0) return 0;
  return letters.where(_isLatin).length / total;
}

double cjkRatio(String text) {
  final letters = text.split('').where((ch) => !ch.trim().isEmpty);
  final total = letters.length;
  if (total == 0) return 0;
  return letters.where(_isCjk).length / total;
}

double hangulRatio(String text) {
  final letters = text.split('').where((ch) => !ch.trim().isEmpty);
  final total = letters.length;
  if (total == 0) return 0;
  return letters.where(_isHangul).length / total;
}

bool _isLatin(String ch) =>
    RegExp(r'^[A-Za-zÀ-ÿ]$').hasMatch(ch);

bool _isCjk(String ch) => RegExp(r'^[\u4e00-\u9fff]$').hasMatch(ch);

bool _isKana(String ch) => RegExp(r'^[\u3040-\u30ff]$').hasMatch(ch);

bool _isHangul(String ch) => RegExp(r'^[\uac00-\ud7af]$').hasMatch(ch);
