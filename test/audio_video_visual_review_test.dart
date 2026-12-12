import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_glass_dialog.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/call/group/group_call_screen_picker.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final file = File('/System/Library/Fonts/Supplemental/Arial.ttf');
    if (await file.exists()) {
      final loader = FontLoader('NavoReview');
      loader.addFont(
        file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
      await loader.load();
    }
  });
  for (final dark in [false, true]) {
    testWidgets(
      'glass confirmation remains legible in ${dark ? 'dark' : 'light'} fallback',
      (tester) async {
        tester.view.physicalSize = const Size(900, 650);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final boundary = GlobalKey();
        final theme = ThemeData(
          fontFamily: 'NavoReview',
          extensions: [dark ? AppColors.dark : AppColors.light],
          brightness: dark ? Brightness.dark : Brightness.light,
        );
        Widget dialog(bool glass) {
          final title = Text('End for everyone?');
          final content = Text('End this session for all participants?');
          final actions = <Widget>[
            TextButton(onPressed: () {}, child: Text('Cancel')),
            NavoGlassButton(
              onPressed: () {},
              prominent: true,
              tint: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
              child: Text('End session'),
            ),
          ];
          return glass
              ? NavoGlassDialog(
                  title: title,
                  content: content,
                  actions: actions,
                )
              : AlertDialog(title: title, content: content, actions: actions);
        }

        for (final glass in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(900, 650),
                  disableAnimations: true,
                  highContrast: true,
                ),
                child: RepaintBoundary(
                  key: boundary,
                  child: Scaffold(body: Center(child: dialog(glass))),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('End for everyone?'), findsOneWidget);
          expect(tester.takeException(), isNull);
          final render =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await render.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            final file = File(
              'docs/validation/audio-video/${dark ? 'dark' : 'light'}-${glass ? 'glass' : 'material'}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          });
        }
      },
    );
  }
  testWidgets('shared picker fits scaled text and exposes source selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(1000, 800),
            textScaler: TextScaler.linear(1.5),
            disableAnimations: true,
          ),
          child: GroupCallScreenPicker(
            sources: const [
              {'id': '1', 'name': 'Display 1', 'isDisplay': true},
              {'id': '2', 'name': 'Navo', 'isDisplay': false},
            ],
            preview: (_, _) async => null,
            replacesCamera: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Display 1'), findsOneWidget);
    expect(find.text('Navo'), findsOneWidget);
    expect(
      find.text(AppStrings.t('groupCallScreenReplacesCamera')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('screen-source-2')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
