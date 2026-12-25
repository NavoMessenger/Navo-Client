import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/os_deep_link_controller.dart';
import 'package:navo/app/theme_link_controller.dart';
import 'package:xml/xml.dart';

void main() {
  group('Telegram OS deep-link registration', () {
    test('only app_links handles OS URLs on Android and iOS', () {
      final manifest = XmlDocument.parse(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      );
      final activity = manifest
          .findAllElements('activity')
          .singleWhere(
            (node) => node.getAttribute('android:name') == '.MainActivity',
          );
      final setting = activity
          .findElements('meta-data')
          .singleWhere(
            (node) =>
                node.getAttribute('android:name') ==
                'flutter_deeplinking_enabled',
          );
      expect(setting.getAttribute('android:value'), 'false');
      final plist = XmlDocument.parse(
        File('ios/Runner/Info.plist').readAsStringSync(),
      );
      final key = plist
          .findAllElements('key')
          .singleWhere((node) => node.innerText == 'FlutterDeepLinkingEnabled');
      expect(key.nextElementSibling?.name.local, 'false');
    });

    testWidgets('launch and subsequent URLs are delivered once per event', (
      tester,
    ) async {
      const channel = EventChannel('com.llfbandit.app_links/events');
      const launch = 'https://t.me/example/123';
      final messenger = tester.binding.defaultBinaryMessenger;
      late MockStreamHandlerEventSink sink;
      messenger.setMockStreamHandler(
        channel,
        MockStreamHandler.inline(
          onListen: (_, events) {
            sink = events;
            events.success(launch);
          },
        ),
      );
      final links = OsDeepLinkController.shared;
      final themes = ThemeLinkController.shared;
      addTearDown(() {
        links.dispose();
        themes.dispose();
        messenger.setMockStreamHandler(channel, null);
      });
      themes.start();
      links.start();
      links.start();
      await tester.pump();
      expect(links.consumeNext(), launch);
      expect(links.pendingUrls, isEmpty);
      const next = 'tg://resolve?domain=example';
      sink.success(next);
      sink.success(launch);
      await tester.pump();
      expect(links.pendingUrls, [next, launch]);
      expect(themes.pending, isNull);
    });

    test('Android accepts tg and Telegram HTTPS hosts', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, contains('android:scheme="tg"'));
      for (final host in const <String>{
        'navo.social',
        't.me',
        'www.t.me',
        'telegram.me',
        'www.telegram.me',
        'telegram.dog',
        'www.telegram.dog',
      }) {
        expect(manifest, contains('android:host="$host"'));
      }
    });

    test('iOS and macOS register the tg URL scheme', () {
      for (final path in const [
        'ios/Runner/Info.plist',
        'macos/Runner/Info.plist',
      ]) {
        final plist = File(path).readAsStringSync();
        expect(plist, contains('<string>im.navo.app.telegram</string>'));
        expect(plist, contains('<string>tg</string>'));
      }
    });

    test('Windows installer registers tg links for the Navo executable', () {
      final installer = File(
        'windows/packaging/exe/inno_setup.iss',
      ).readAsStringSync();

      expect(installer, contains(r'Software\Classes\Navo.Telegram'));
      expect(
        installer,
        contains(
          'Subkey: "Software\\Classes\\Navo.Telegram\\shell\\open\\command"',
        ),
      );
      expect(
        installer,
        contains(r'Software\Navo\Capabilities\UrlAssociations'),
      );
      expect(installer, contains(r'Software\RegisteredApplications'));
      expect(
        installer,
        contains('ValueName: "tg"; ValueData: "Navo.Telegram"'),
      );
      expect(installer, contains('""%1""'));
    });

    test('all incoming Telegram URLs use the shared in-app router', () {
      final controller = File(
        'lib/app/os_deep_link_controller.dart',
      ).readAsStringSync();

      expect(controller, contains('TelegramLinkParser.isTelegramLink(url)'));
      expect(controller, contains('origin: TelegramLinkOrigin.externalOs'));
      expect(
        controller,
        contains('unawaited(_dispatchUrl(c, url).catchError((_) {}))'),
      );
      expect(
        controller,
        contains('NavoRouter.openPage(context, CommunityBadgeClaimView'),
      );
    });

    test('OAuth processing is gated by the link origin', () {
      final handler = File('lib/chat/link_handler.dart').readAsStringSync();
      final oauth = File('lib/chat/oauth_link_handler.dart').readAsStringSync();

      expect(
        handler,
        contains('enum TelegramLinkOrigin { inApp, externalOs }'),
      );
      expect(handler, contains('origin == TelegramLinkOrigin.inApp'));
      expect(handler, contains('showInAppOauthSafetyNotice(context)'));
      expect(oauth, contains("'@type': 'getOauthLinkInfo'"));
      expect(oauth, contains("'@type': 'checkOauthRequestMatchCode'"));
      expect(oauth, contains("'@type': 'acceptOauthRequest'"));
      expect(oauth, contains("'@type': 'declineOauthRequest'"));
      expect(oauth, contains('LaunchMode.externalApplication'));
    });

    test('default-handler controls remain user initiated', () {
      final dart = File(
        'lib/platform/telegram_protocol_handler.dart',
      ).readAsStringSync();
      final mac = File('macos/Runner/NavoChannels.swift').readAsStringSync();
      final android = File(
        'android/app/src/main/kotlin/im/navo/app/MainActivity.kt',
      ).readAsStringSync();
      final windows = File(
        'windows/runner/navo_channels.cpp',
      ).readAsStringSync();

      expect(dart, contains("invokeMethod<bool>('requestDefault')"));
      expect(mac, contains('LSSetDefaultHandlerForURLScheme'));
      expect(android, contains('ACTION_APP_OPEN_BY_DEFAULT_SETTINGS'));
      expect(
        windows,
        contains('ms-settings:defaultapps?registeredAppUser=Navo'),
      );
    });
  });
}
