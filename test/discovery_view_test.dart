import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/moments/discovery/discovery.dart';
import 'package:navo/moments/discovery/store.dart';
import 'package:navo/moments/moments_view.dart';
import 'package:navo/theme/chat_wallpaper.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final locale in [
    'zh_Hans',
    'zh_Hant',
    'en',
    'ja',
    'ko',
    'de',
    'es',
    'fr',
  ]) {
    for (final size in [const Size(360, 800), const Size(1024, 768)]) {
      testWidgets('$locale four tabs, independent swipe and menu at $size', (
        tester,
      ) async {
        final previous = Intl.defaultLocale;
        addTearDown(() => Intl.defaultLocale = previous);
        Intl.defaultLocale = locale;
        String t(String key) => AppStrings.t('discovery$key');
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        final s = DiscoverySession(
          0,
          1,
          DiscoveryStore(sqlite3.openInMemory(), '1'),
          () => true,
          () {},
          read: (request) async {
            expect(request['@type'], 'getMe');
            return {'id': 1, 'first_name': 'Tester'};
          },
        );
        Discovery.shared.useTestSession(s);
        addTearDown(() {
          Discovery.shared.useTestSession(null);
          s.close();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ChangeNotifierProvider(
            create: (_) => ThemeController(prefs),
            child: const MaterialApp(
              home: Scaffold(
                body: EmbeddedWallpaperScope(
                  showWallpaper: false,
                  child: MomentsView(),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        for (final label in [
          t('ForYou'),
          t('Latest'),
          t('Radar'),
          t('Series'),
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        int index() =>
            DefaultTabController.of(tester.element(find.byType(TabBar))).index;
        expect(index(), 0);
        await tester.fling(
          find.byType(TabBarView),
          Offset(-size.width * .8, 0),
          1000,
        );
        await tester.pumpAndSettle();
        expect(index(), 1);
        await tester.tap(find.text(t('Radar')));
        await tester.pumpAndSettle();
        expect(find.text(t('FollowTopic')), findsOneWidget);
        await tester.tap(find.text(t('FollowTopic')));
        await tester.pumpAndSettle();
        expect(find.text(t('Term')), findsOneWidget);
        expect(find.text(t('Save')), findsOneWidget);
        Navigator.pop(tester.element(find.text(t('Term'))));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('Series')));
        await tester.pumpAndSettle();
        expect(find.text(t('FollowSeries')), findsOneWidget);
        await tester.tap(find.byTooltip(t('Menu')));
        await tester.pumpAndSettle();
        for (final label in [
          t('Stories'),
          t('Music'),
          t('Videos'),
          t('Settings'),
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        await tester.tap(find.text(t('Settings')));
        await tester.pumpAndSettle();
        expect(find.text(t('Sync')), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
