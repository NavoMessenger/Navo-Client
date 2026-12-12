import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/settings/proxy_catalog.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/settings/proxy_view.dart';
import 'package:navo/settings/web_proxy/web_proxy_store.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'offline WEB actions stay separated at narrow and desktop widths',
    (tester) async {
      const secret = '000102030405060708090a0b0c0d0e0f';
      const local = ProxyConfig(
        configured: true,
        enabled: true,
        type: 'webproxy',
        server: 'my-very-long-web-proxy.example.com/My-App',
        port: 443,
        secret: secret,
      );
      SharedPreferences.setMockInitialValues({
        'navo.proxy.ownership.migrated.v1': true,
        'navo.proxy.catalog.at': DateTime.now().toIso8601String(),
        'navo.proxy.catalog.json': jsonEncode({
          'proxies': [
            {
              'type': 'webproxy',
              'server': 'catalog.example.com',
              'secret': secret,
              'location': 'A long catalog location',
            },
          ],
        }),
      });
      ProxyCatalog.resetForTest();
      await WebProxyStore.save(local);
      await ProxyConfig.save(local);
      final theme = ThemeController(await SharedPreferences.getInstance());
      final shares = <Map>[];
      for (final name in [
        'dev.fluttercommunity.plus/connectivity',
        'dev.fluttercommunity.plus/connectivity_status',
      ]) {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(name),
          (_) async => ['wifi'],
        );
      }
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        (call) async {
          shares.add(call.arguments as Map);
          return 'shared';
        },
      );
      tester.view.physicalSize = const Size(320, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        theme.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        for (final name in [
          'dev.fluttercommunity.plus/connectivity',
          'dev.fluttercommunity.plus/connectivity_status',
          'dev.fluttercommunity.plus/share',
        ]) {
          binding.defaultBinaryMessenger.setMockMethodCallHandler(
            MethodChannel(name),
            null,
          );
        }
      });
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: const ProxyView(allowOfflineSave: true),
          ),
        ),
      );
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('WEB'), findsWidgets);
      final buttons = find.byTooltip(
        AppStrings.t(AppStringKeys.topicChatShare),
      );
      expect(buttons, findsNWidgets(2));
      for (final width in [320.0, 800.0]) {
        tester.view.physicalSize = Size(width, 950);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.ensureVisible(buttons.last);
        final shareRect = tester.getRect(buttons.last);
        final rowButtons = find
            .byType(NavoGlassIconButton)
            .evaluate()
            .where(
              (element) =>
                  (tester.getRect(find.byWidget(element.widget)).center.dy -
                          shareRect.center.dy)
                      .abs() <
                  1,
            )
            .toList();
        expect(rowButtons, hasLength(3));
        final surfaces =
            rowButtons
                .map(
                  (element) => tester.getRect(
                    find.descendant(
                      of: find.byWidget(element.widget),
                      matching: find.byType(glass.GlassIconButton),
                    ),
                  ),
                )
                .toList()
              ..sort((a, b) => a.left.compareTo(b.left));
        for (var i = 1; i < surfaces.length; i++) {
          expect(
            surfaces[i].left - surfaces[i - 1].right,
            greaterThanOrEqualTo(8),
          );
        }
        expect(tester.takeException(), isNull);
      }
      await tester.tap(buttons.last);
      await tester.pump();
      expect(shares, hasLength(1));
      expect(Uri.parse(shares.single['text'] as String).path, '/webproxy');
      expect(shares.single['originWidth'], greaterThan(0));
      expect((await ProxyConfig.load()).pingIdentity, local.pingIdentity);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
