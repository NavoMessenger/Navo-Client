import 'package:flutter_test/flutter_test.dart';
import 'package:navo/miniapp/mini_app_bridge.dart';

void main() {
  test('parseMiniAppBridgeMessage reads JSON payload', () {
    final parsed = parseMiniAppBridgeMessage(
      '{"eventType":"web_app_close","eventData":""}',
    );
    expect(parsed?.eventType, 'web_app_close');
    expect(parsed?.eventData, '');
  });

  test('parseMiniAppBridgeMessage reads newline payload', () {
    final parsed = parseMiniAppBridgeMessage('web_app_data_send\nhello');
    expect(parsed?.eventType, 'web_app_data_send');
    expect(parsed?.eventData, 'hello');
  });

  test('handleMiniAppEvent routes close and sendData', () async {
    var closed = false;
    String? data;
    await handleMiniAppEvent(
      eventType: 'web_app_data_send',
      eventData: 'payload',
      onClose: () async => closed = true,
      onSendData: (value) async => data = value,
      onOpenLink: (_) async {},
      onOpenTelegramLink: (_) async {},
    );
    expect(data, 'payload');
    expect(closed, isFalse);

    await handleMiniAppEvent(
      eventType: 'web_app_close',
      eventData: '',
      onClose: () async => closed = true,
      onSendData: (_) async {},
      onOpenLink: (_) async {},
      onOpenTelegramLink: (_) async {},
    );
    expect(closed, isTrue);
  });

  test('handleMiniAppEvent extracts open_link url', () async {
    String? opened;
    await handleMiniAppEvent(
      eventType: 'web_app_open_link',
      eventData: '{"url":"https://example.com"}',
      onClose: () async {},
      onSendData: (_) async {},
      onOpenLink: (url) async => opened = url,
      onOpenTelegramLink: (_) async {},
    );
    expect(opened, 'https://example.com');
  });
}
