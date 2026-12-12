//
//  ai_safety.dart
//
//  Privacy guard for AI features: messages that look like verification codes,
//  passwords, card data or other secrets are dropped before any context is
//  sent to the model.
//

class AiSafety {
  AiSafety._();

  static final RegExp _sensitive = RegExp(
    r'验证码|两步验证|2fa|two[- ]factor|登录码|login code|'
    r'密码|password|passcode|卡号|卡密|银行卡|cvv|'
    r'otp|one[- ]time|credit card|debit card|恢复码|recovery code',
    caseSensitive: false,
  );

  /// Drops lines that likely contain secrets (in any writing direction).
  static List<String> sanitizeContext(Iterable<String> lines) => [
    for (final line in lines)
      if (line.trim().isNotEmpty && !_sensitive.hasMatch(line)) line.trim(),
  ];

  static bool isSensitive(String text) => _sensitive.hasMatch(text);
}
