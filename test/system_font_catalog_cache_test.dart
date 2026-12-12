import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/system_font_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/fonts');
  setUp(SystemFontCatalog.resetCache);
  tearDown(() {
    SystemFontCatalog.resetCache();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  test('concurrent pickers and reopen share native enumeration', () async {
    final gate = Completer<List<String>>();
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) {
          calls++;
          return gate.future;
        });
    final first = SystemFontCatalog.loadFonts(),
        second = SystemFontCatalog.loadFonts();
    gate.complete([' Zebra ', 'Arial', 'Arial', '']);
    expect(await first, ['Arial', 'Zebra']);
    expect(await second, ['Arial', 'Zebra']);
    expect(await SystemFontCatalog.loadFonts(), ['Arial', 'Zebra']);
    expect(calls, 1);
  });
  test(
    'failed native enumeration retries and explicit refresh sees new fonts',
    () async {
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            if (++calls == 1) throw PlatformException(code: 'busy');
            return ['font$calls'];
          });
      expect(await SystemFontCatalog.loadFonts(), isEmpty);
      expect(await SystemFontCatalog.loadFonts(), ['font2']);
      expect(await SystemFontCatalog.loadFonts(forceRefresh: true), ['font3']);
      expect(calls, 3);
    },
  );
}
