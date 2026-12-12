import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/plus/plus_view.dart';

// Opt-in rendered purchase-page fixtures; no StoreKit or real account data.
const font = String.fromEnvironment('NAVO_VISUAL_FONT');
const output = String.fromEnvironment('NAVO_VISUAL_OUTPUT');
void main() {
  setUpAll(() async {
    if (font.isEmpty) return;
    final loader = FontLoader('Preview');
    loader.addFont(
      Future.value(ByteData.sublistView(await File(font).readAsBytes())),
    );
    await loader.load();
    final icons = FontLoader('MaterialIcons');
    icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  for (final locale in ['zh_CN', 'en']) {
    for (final brightness in Brightness.values) {
      testWidgets('$locale ${brightness.name} purchase preview', (
        tester,
      ) async {
        Intl.defaultLocale = locale;
        addTearDown(() => Intl.defaultLocale = null);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const key = ValueKey('preview');
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              fontFamily: 'Preview',
              brightness: brightness,
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xff6354e8),
                brightness: brightness,
              ),
            ),
            home: RepaintBoundary(
              key: key,
              child: Scaffold(
                appBar: AppBar(
                  leading: const BackButton(),
                  title: const Text('Navo Plus'),
                ),
                body: SafeArea(
                  child: PlusOffer(
                    active: false,
                    sandbox: false,
                    accountName: 'Alex',
                    price: locale == 'en' ? r'$7.99' : '¥48.00',
                    annualPrice: locale == 'en' ? r'$7.99' : '¥48.00',
                    monthlyPrice: locale == 'en' ? r'$0.99' : '¥6.00',
                    onPeriod: (_) {},
                    supported: true,
                    busy: false,
                    discloseVerification: true,
                    status: null,
                    onBuy: () {},
                    onRestore: () {},
                    onRetry: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (output.isNotEmpty) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(key),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(output).create(recursive: true);
            await File(
              '$output/plus-$locale-${brightness.name}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      }, skip: font.isEmpty);
    }
  }
}
