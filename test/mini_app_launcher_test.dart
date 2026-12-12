import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/miniapp/mini_app_launcher.dart';

void main() {
  test('extracts nested webAppUrl from webAppInfo', () {
    final info = <String, dynamic>{
      '@type': 'webAppInfo',
      'launch_id': '123',
      'url': {
        '@type': 'webAppUrl',
        'url': 'https://example.com/app',
        'require_same_origin': true,
      },
    };
    expect(extractMiniAppUrl(info), 'https://example.com/app');
  });

  test('extracts flat WebAppUrl', () {
    final info = <String, dynamic>{
      '@type': 'webAppUrl',
      'url': 'https://example.com/flat',
      'require_same_origin': false,
    };
    expect(extractMiniAppUrl(info), 'https://example.com/flat');
  });

  test('Mini App chrome has no button that opens the corresponding bot', () {
    final page = File('lib/miniapp/mini_app_page.dart').readAsStringSync();
    final host = File(
      'lib/miniapp/mini_app_window_host.dart',
    ).readAsStringSync();

    expect(page, isNot(contains('_buildTitlePill')));
    expect(page, isNot(contains('_openBotProfile')));
    expect(host, isNot(contains('openBotProfile')));
    // Keep the Telegram WebApp BackButton contract: this is in-app history,
    // not navigation back to the bot profile.
    expect(page, contains("'back_button_pressed'"));
  });
}
