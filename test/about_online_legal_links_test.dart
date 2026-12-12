import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('About uses hosted legal pages and has no open-source-license row', () {
    final source = File('lib/settings/about_view.dart').readAsStringSync();

    expect(source, contains('openLink(context, LegalUrls.privacyPolicy)'));
    expect(source, contains('openLink(context, LegalUrls.termsOfService)'));
    expect(source, isNot(contains('LegalDocument.licenses')));
    expect(source, isNot(contains('aboutOpenSourceLicenses')));
  });

  test('Login consent uses the same hosted privacy and terms pages', () {
    final source = File('lib/auth/terms_sheet.dart').readAsStringSync();

    expect(source, contains('openLink(context, LegalUrls.privacyPolicy)'));
    expect(source, contains('openLink(context, LegalUrls.termsOfService)'));
    expect(source, contains('www.navo.im/privacy.html'));
    expect(source, contains('www.navo.im/terms.html'));
    expect(source, isNot(contains('LegalDocumentView.open')));
    expect(source, isNot(contains('LegalDocument.privacy')));
    expect(source, isNot(contains('LegalDocument.terms')));
  });

  test('Plus page and quick purchase sheet use hosted legal pages', () {
    for (final path in [
      'lib/plus/plus_view.dart',
      'lib/plus/plus_ad_prompt.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, contains('openLink(context, LegalUrls.privacyPolicy)'));
      expect(source, contains('openLink(context, LegalUrls.termsOfService)'));
      expect(source, isNot(contains('LegalDocumentView.open')));
      expect(source, isNot(contains('LegalDocument.privacy')));
      expect(source, isNot(contains('LegalDocument.terms')));
    }
  });
}
