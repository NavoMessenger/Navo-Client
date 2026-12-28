import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:navo/chat_tools/tools_store.dart';
import 'package:navo/chat_tools/tools_ui.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const output = String.fromEnvironment('NAVO_UI_PREVIEW_DIR');
void main() {
  for (final (variant, dark, size) in const [
    ('light', false, Size(390, 844)),
    ('dark', true, Size(340, 690)),
    ('wide', false, Size(1024, 768)),
  ]) {
    testWidgets('chat tools preview $variant', (tester) async {
      await initializeDateFormatting();
      final locale = Intl.defaultLocale;
      Intl.defaultLocale = 'zh_CN';
      addTearDown(() => Intl.defaultLocale = locale);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        for (final (family, file) in [
          ('Preview', 'SFNS.ttf'),
          ('Han', 'STHeiti Light.ttc'),
        ]) {
          final loader = FontLoader(family);
          loader.addFont(
            File(
              '/System/Library/Fonts/$file',
            ).readAsBytes().then(ByteData.sublistView),
          );
          await loader.load();
        }
        final manifest =
            jsonDecode(await rootBundle.loadString('FontManifest.json'))
                as List;
        for (final entry in manifest) {
          final loader = FontLoader(entry['family'] as String);
          for (final asset in entry['fonts'] as List) {
            loader.addFont(rootBundle.load(asset['asset'] as String));
          }
          await loader.load();
        }
      });
      final rows = <Json>[
        for (final (i, t) in [
          '我和阿泽一起，2人，已付 120 元',
          '周六可以，1人 60元',
          '我们这边 3 人，180 元',
          '我再确认一下时间',
        ].indexed)
          {
            'id': i + 1,
            'chat': -1,
            'title': '周末徒步小队',
            'text': t,
            'author': ['小夏', '阿南', 'Lucas', '小雨'][i],
            'date': 1798176000 + i * i * 1800,
          },
      ];
      addTearDown(() {
        tools.notes.clear();
        tools.rules.clear();
        tools.hits.clear();
      });
      for (final (i, t) in [
        '周五前确认出行人数，预订车票',
        '等领队发集合点定位',
        '把路线图发给阿南',
      ].indexed) {
        tools.notes['-1:${i + 1}'] = {
          ...rows[i],
          'note': t,
          'kind': [1, 2, 0][i],
          'due': DateUtils.addDaysToDate(
            DateTime.now(),
            i,
          ).millisecondsSinceEpoch,
        };
      }
      for (final (i, t) in [
        '周六徒步活动开放报名，上午 9 点在地铁站集合。',
        '新路线：西山环线 8 公里，适合周末半日徒步。',
        '轻量徒步背包补货，限时 199 元。',
      ].indexed) {
        tools.hits['$i'] = {
          ...rows[i],
          'text': t,
          'title': ['周末徒步小队', '城市漫游', '装备精选'][i],
        };
      }
      tools.rules['1'] = {'word': '徒步', 'chat': -1, 'title': '周末徒步小队'};
      SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
      final prefs = await SharedPreferences.getInstance();
      final palette = dark ? AppColors.dark : AppColors.light;
      final key = GlobalKey();
      late BuildContext ctx;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ChangeNotifierProvider(
            create: (_) => ThemeController(prefs),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: navoComponentTheme(
                ThemeData(
                  colorScheme: navoColorScheme(
                    palette,
                    dark ? Brightness.dark : Brightness.light,
                  ),
                  extensions: [palette],
                  scaffoldBackgroundColor: palette.background,
                  fontFamily: 'Preview',
                  fontFamilyFallback: const ['Han'],
                ),
              ),
              home: Builder(
                builder: (context) {
                  ctx = context;
                  return const Scaffold(
                    body: SafeArea(child: ToolsInbox(inbox: SizedBox.shrink())),
                  );
                },
              ),
            ),
          ),
        ),
      );
      Future<void> shot(String name) async {
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(
            pixelRatio: size.width > 600 ? 1 : 1.5,
          );
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          await File(
            '$output/$name-$variant.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      Future<void> close() async {
        await tester.tap(find.byType(CloseButton).last);
        await tester.pumpAndSettle();
      }

      await tester.pumpAndSettle();
      final preview0 = showOrganizedRows(
        ctx,
        rows,
        active: () => true,
        verified: () async => true,
        jump: (_) {},
        poll: (_, _, _) async => false,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('table')));
      await shot('organize');
      await close();
      await preview0;
      final preview1 = skills(ctx, const Recipe('', LayoutKind.list));
      await shot('skills');
      await close();
      await preview1;
      final preview2 = editNote(ctx, rows.first);
      await shot('memory');
      await close();
      await preview2;
      final preview3 = timeMap(ctx, [
        for (final r in rows)
          ChatMessage(
            id: r['id'],
            isOutgoing: false,
            date: r['date'],
            text: r['text'],
          ),
      ]);
      await shot('map');
      await close();
      await preview3;
      await tester.tap(find.text(tr('Pending')));
      await shot('notes');
      await tester.tap(find.text(tr('Following')));
      await shot('radar');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }, skip: output.isEmpty || !Platform.isMacOS);
  }
}
