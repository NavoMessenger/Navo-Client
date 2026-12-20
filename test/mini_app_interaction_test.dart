import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/glass_popup_menu.dart';
import 'package:navo/miniapp/mini_app_bridge.dart';
import 'package:navo/miniapp/mini_app_page.dart';
import 'package:navo/miniapp/mini_app_webview_host.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Web implements MiniAppWebViewSession {
  late ValueChanged<String> message;
  late ValueChanged<String> begin, finish, error;
  final scripts = <String>[];
  int reloads = 0, starts = 0;
  void post(String event, [Map<String, dynamic> data = const {}]) =>
      message(jsonEncode({'eventType': 'web_app_$event', 'eventData': data}));
  @override
  Future<void> start({
    required String url,
    required MiniAppBridgeMessageCallback onBridgeMessage,
    ValueChanged<String>? onPageStarted,
    ValueChanged<String>? onPageFinished,
    ValueChanged<String>? onLoadError,
  }) async {
    starts++;
    message = onBridgeMessage;
    begin = onPageStarted!;
    finish = onPageFinished!;
    error = onLoadError!;
  }

  @override
  Widget build(BuildContext context) => const Text('Mini content');
  @override
  Future<void> runJavaScript(String script) async {
    scripts.add(script);
  }

  @override
  Future<void> dispose() async {}
  @override
  Future<void> reload() async {
    reloads++;
  }
}

void main() {
  test('link paths stay on Telegram and unsafe schemes are rejected', () {
    expect(
      miniAppLink('{"path_full":"bot?start=abc"}', telegram: true),
      'https://t.me/bot?start=abc',
    );
    expect(
      miniAppLink('{"path_full":"//other.example/"}', telegram: true),
      isNull,
    );
    expect(
      miniAppLink('{"url":"https://t.me.fake.org"}', telegram: true),
      isNull,
    );
    expect(miniAppLink('{"url":"javascript:alert(1)"}'), isNull);
    expect(miniAppLink('file:///private'), isNull);
  });
  test('popup input bounds and safe callback serialization', () {
    expect(
      parseMiniAppPopup({
        'message': 'hello',
        'buttons': [
          {'type': 'ok'},
        ],
      })?.buttons.single.id,
      '',
    );
    expect(
      parseMiniAppPopup({
        'message': 'x' * 257,
        'buttons': [
          {'type': 'ok'},
        ],
      }),
      isNull,
    );
    expect(
      parseMiniAppPopup({
        'message': 'hello',
        'buttons': [
          {'type': 'other'},
        ],
      }),
      isNull,
    );
    expect(
      parseMiniAppPopup({
        'message': 'hello',
        'buttons': List.filled(4, {'type': 'ok'}),
      }),
      isNull,
    );
    expect(
      miniAppReceiveEventScript('popup_closed', {'button_id': '"abc'}),
      contains('tg.WebView'),
    );
  });
  test('send data preserves inner JSON and applies byte limit', () async {
    final received = <String>[];
    for (final data in ['{"key":42}', '汉' * 1400, '', 'a' * 4096]) {
      await handleMiniAppEvent(
        eventType: 'web_app_data_send',
        eventData: jsonEncode({'data': data}),
        onClose: () async {},
        onSendData: (value) async => received.add(value),
        onOpenLink: (_) async {},
        onOpenTelegramLink: (_) async {},
      );
    }
    expect(received, ['{"key":42}', 'a' * 4096]);
  });
  late _Web web;
  late TdClient client;
  late ThemeController theme;
  late List<Map<String, dynamic>> requests;
  late Completer<Map<String, dynamic>> response;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? reply;
  setUp(() async {
    reply = null;
    SharedPreferences.setMockInitialValues({});
    theme = ThemeController(await SharedPreferences.getInstance());
    web = _Web();
    requests = [];

    client = TdClient.forTesting(
      clients: {0: 77, 1: 88},
      query: (request, id) async {
        requests.add(request);
        return reply?.call(request) ?? response.future;
      },
    );
  });
  final pageKey = GlobalKey();
  Future<void> open(WidgetTester tester, {String button = ''}) async {
    response = Completer();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<bool>(
                  builder: (_) => MiniAppPage(
                    key: pageKey,
                    args: MiniAppLaunchArgs(
                      url: 'https://example.invalid/',
                      botUserId: 42,
                      kind: MiniAppLaunchKind.urlOnly,
                      buttonText: button,
                    ),
                    client: client,
                    sessionFactory: () => web,
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    web.finish('https://example.invalid/');
    await tester.pumpAndSettle();
  }

  testWidgets(
    'mobile controls dispatch both presses, intercept system back and reset on navigation',
    (tester) async {
      await open(tester);
      web.post('setup_main_button', {'text': 'Submit', 'is_visible': true});
      web.post('setup_secondary_button', {
        'text': 'Later',
        'is_visible': true,
        'position': 'bottom',
      });
      web.post('setup_back_button', {'is_visible': true});
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.text('Later')).dy,
        greaterThan(tester.getCenter(find.text('Submit')).dy),
      );
      await tester.tap(find.text('Submit'));
      await tester.tap(find.text('Later'));
      await tester.binding.handlePopRoute();
      await tester.pump();
      for (final event in [
        'main_button_pressed',
        'secondary_button_pressed',
        'back_button_pressed',
        'theme_changed',
        'viewport_changed',
      ]) {
        expect(
          web.scripts.any((js) => js.contains(event)),
          isTrue,
          reason: event,
        );
      }
      web.begin('next');
      web.finish('next');
      await tester.pumpAndSettle();
      expect(find.text('Later'), findsNothing);
      expect(find.text('Submit'), findsNothing);
    },
  );
  testWidgets('phone menu routes settings to the Mini App', (tester) async {
    await open(tester);
    web.post('setup_settings_button', {'is_visible': true});
    await tester.pumpAndSettle();
    await tester.tap(find.byType(GlassPopupMenu<void>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(
      web.scripts.where((js) => js.contains('settings_button_pressed')),
      hasLength(1),
    );
  });

  testWidgets('custom methods preserve typed JSON and bind the launch bot', (
    tester,
  ) async {
    await open(tester);
    web.post('invoke_custom_method', {
      'req_id': 'a',
      'method': 'getStorageValues',
      'params': {
        'keys': ['x'],
      },
      'bot_user_id': 900,
    });
    response.complete({'result': '{"x":true}'});
    await tester.pumpAndSettle();
    expect(requests.single, {
      '@type': 'sendWebAppCustomRequest',
      'bot_user_id': 42,
      'method': 'getStorageValues',
      'parameters': '{"keys":["x"]}',
    });
    expect(web.scripts.last, contains('"req_id":"a","result":{"x":true}'));
  });

  testWidgets('fullscreen preserves the live WebView and exits on back', (
    tester,
  ) async {
    await open(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (method) async => null,
    );
    web.post('request_fullscreen');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fullscreen_exit), findsOneWidget);
    expect(web.scripts.any((s) => s.contains('"is_fullscreen":true')), isTrue);
    web.post('request_fullscreen');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(web.scripts.last, contains('ALREADY_FULLSCREEN'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(web.scripts.any((s) => s.contains('"is_fullscreen":false')), isTrue);
    expect(web.starts, 1);
    expect(find.text('Mini content'), findsOneWidget);
  });

  testWidgets('scanner may be closed before its first camera frame', (
    tester,
  ) async {
    await open(tester);
    web.post('open_scan_qr_popup');
    web.post('close_scan_qr_popup');
    await tester.pumpAndSettle();
    expect(
      web.scripts.where((e) => e.contains('scan_qr_popup_closed')),
      hasLength(1),
    );
    expect(find.text('Mini content'), findsOneWidget);
  });

  testWidgets('write access requires confirmation, phone can be declined', (
    tester,
  ) async {
    reply = (r) async {
      if (r['@type'] == 'canBotSendMessages') throw TdError({'code': 404});
      if (r['@type'] == 'getUser') {
        return {
          'usernames': {
            'active_usernames': ['demo_bot'],
          },
        };
      }
      return {'@type': 'ok'};
    };
    await open(tester);
    web.post('request_write_access');
    await tester.pumpAndSettle();
    expect(find.textContaining('@demo_bot'), findsOneWidget);
    expect(
      requests.any((r) => r['@type'] == 'allowBotToSendMessages'),
      isFalse,
    );
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(requests.last, {
      '@type': 'allowBotToSendMessages',
      'bot_user_id': 42,
    });
    expect(web.scripts.last, contains('"status":"allowed"'));
    web.post('request_phone');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r['@type'] == 'getMe'), isFalse);
    expect(
      web.scripts.last,
      contains('"phone_requested", {"status":"cancelled"}'),
    );
  });

  testWidgets('contact is sent only to the confirmed bot', (tester) async {
    reply = (r) async => switch (r['@type']) {
      'getUser' => {'first_name': 'Bot'},
      'getUserFullInfo' => {
        'block_list': {'@type': 'blockListMain'},
      },
      'getMe' => {'id': 111, 'phone_number': '1234', 'first_name': 'Me'},
      'createPrivateChat' => {'id': 42},
      'sendMessage' => {'@type': 'message', 'id': 10},
      _ => {'@type': 'ok'},
    };
    await open(tester);
    web.post('request_phone', {'bot_user_id': 123});
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Unblock +'));
    await tester.pumpAndSettle();
    expect(requests.last['chat_id'], 42);
    expect(
      requests.last['input_message_content']['contact']['phone_number'],
      '1234',
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(
      web.scripts.join(),
      contains('"phone_requested", {"status":"sent"}'),
    );
    expect(web.scripts.any((s) => s.contains('1234')), isFalse);
  });

  for (final accept in [false, true]) {
    testWidgets('Stars payment requires exact confirmation ($accept)', (
      tester,
    ) async {
      reply = (r) async => switch (r['@type']) {
        'getPaymentForm' => {
          'id': '910000000000000123',
          'seller_bot_user_id': 55,
          'type': {'@type': 'paymentFormTypeStars', 'star_count': 25},
          'product_info': {'title': 'Coffee'},
        },
        'getUser' => {
          'usernames': {
            'active_usernames': ['seller_bot'],
          },
        },
        'sendPaymentForm' => {'success': true},
        _ => throw StateError('unexpected method'),
      };
      await open(tester);
      web.post('open_invoice', {'slug': 'coffee'});
      await tester.pumpAndSettle();
      expect(find.text('@seller_bot'), findsOneWidget);
      expect(requests, hasLength(2));
      if (accept) {
        await tester.tap(find.text('Pay ⭐ 25'));
        await tester.pumpAndSettle();
        expect(requests.last['payment_form_id'], '910000000000000123');
        expect(requests.last['credentials'], isNull);
        expect(web.scripts.last, contains('"slug":"coffee","status":"paid"'));
      } else {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(requests, hasLength(2));
        expect(
          web.scripts.last,
          contains('"slug":"coffee","status":"cancelled"'),
        );
      }
    });
  }
  testWidgets(
    'only keyboard launches send, rapid clicks submit once and success closes',
    (tester) async {
      await open(tester, button: 'Order');
      web.post('data_send', {'data': '123'});
      web.post('data_send', {'data': '456'});
      await tester.pump();
      expect(requests.single['data'], '123');
      expect(requests.single['bot_user_id'], 42);
      expect(find.text('Mini content'), findsOneWidget);
      response.complete({'@type': 'ok'});
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
    },
  );
  testWidgets(
    'popup result and denied clipboard are returned without exposing data',
    (tester) async {
      await open(tester);
      web.post('data_send', {'data': 'x'});
      web.post('read_text_from_clipboard', {'req_id': 'abc'});
      web.post('open_popup', {
        'message': 'Question',
        'buttons': [
          {'id': 'yes', 'text': 'Proceed'},
        ],
      });
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      await tester.tap(find.text('Proceed'));
      await tester.pumpAndSettle();
      expect(web.scripts.any((js) => js.contains('"button_id":"yes"')), isTrue);
      expect(
        web.scripts.any(
          (js) => js.contains('"clipboard_text_received", {"req_id":"abc"}'),
        ),
        isTrue,
      );
    },
  );

  testWidgets('account change dismisses both popup and owning page', (
    tester,
  ) async {
    await open(tester);
    web.post('open_popup', {
      'message': 'Question',
      'buttons': [
        {'id': 'ok', 'type': 'ok'},
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('Question'), findsOneWidget);
    MiniAppPage.dismissForAccountChange(pageKey);
    await tester.pumpAndSettle();
    expect(find.text('Question'), findsNothing);
    expect(find.text('Open'), findsOneWidget);
    expect(find.byType(MiniAppPage), findsNothing);
  });

  testWidgets('account change prevents sending to a different client', (
    tester,
  ) async {
    await open(tester, button: 'Order');
    client.activateForTesting(1);
    web.post('data_send', {'data': '123'});
    await tester.pump();
    expect(requests, isEmpty);
  });
  testWidgets('a rejected send leaves the form open for retry', (tester) async {
    await open(tester, button: 'Order');
    web.post('data_send', {'data': 'one'});
    await tester.pump();
    response.completeError(StateError('offline'));
    await tester.pump();
    expect(find.text('Mini content'), findsOneWidget);
    response = Completer();
    web.post('data_send', {'data': 'two'});
    await tester.pump();
    expect(requests.length, 2);
    response.complete({'@type': 'ok'});
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
  });
  testWidgets(
    'closing confirmation can be cancelled and loading errors can retry',
    (tester) async {
      await open(tester);
      web.post('setup_closing_behavior', {'need_confirmation': true});
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Mini content'), findsOneWidget);
      web.error('offline');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(NavoGlyph.arrowsRotate));
      await tester.pump();
      expect(web.reloads, 1);
      web.begin('next');
      web.finish('next');
      await tester.pumpAndSettle();
      expect(find.byIcon(NavoGlyph.arrowsRotate), findsNothing);
    },
  );
}
