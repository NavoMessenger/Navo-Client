import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/full_image_viewer.dart';
import 'package:navo/components/first_frame_image.dart';
import 'package:navo/components/media_loading_backdrop.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_image_loader.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  for (final cancel in [false, true]) {
    testWidgets(
      'album retains visible images until completed or cancelled swipe settles: $cancel',
      (tester) async {
        final dir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('navo-viewer-'),
        );
        final bytes = File('assets/app_icon.png').readAsBytesSync();
        final refs = <TdFileRef>[];
        for (var i = 0; i < 3; i++) {
          final file = File('${dir!.path}/$i.png')..writeAsBytesSync(bytes);
          final ref = TdFileRef(
            id: 8800 + i,
            miniThumb: bytes,
            localPath: file.path,
            localIsCompleted: true,
          );
          refs.add(ref);
          await tester.runAsync(
            () => TdFileCenter.shared.rememberCompletedPathAsync(
              ref.id,
              file.path,
            ),
          );
        }
        final boundary = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            home: RepaintBoundary(
              key: boundary,
              child: FullImageViewer(items: refs),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () async => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        int decodedPages() => tester
            .widgetList<FirstFrameImage>(find.byType(FirstFrameImage))
            .where((image) => image.image != null)
            .length;
        expect(decodedPages(), 1);
        expect(find.byType(MediaLoadingBackdrop), findsNothing);
        expect(find.byType(ImageFiltered), findsNothing);
        final swipe = await tester.startGesture(const Offset(700, 300));
        await swipe.moveBy(const Offset(-30, 0));
        await tester.pump();
        await swipe.moveBy(const Offset(-480, 0));
        await tester.pump();
        await tester.runAsync(
          () async => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        expect(
          tester.widget<PageView>(find.byType(PageView)).controller!.page,
          greaterThan(.5),
        );
        expect(
          decodedPages(),
          2,
          reason:
              'The outgoing page is still visible while the finger is down.',
        );
        expect(find.byType(MediaLoadingBackdrop), findsNothing);
        expect(find.byType(ImageFiltered), findsNothing);
        // The incoming square photo is contained in a landscape viewport.
        // Its visible side margin must remain black throughout the swipe.
        final viewport = tester.getRect(find.byType(PageView));
        final page = tester
            .widget<PageView>(find.byType(PageView))
            .controller!
            .page!;
        final sampleX = (viewport.left + (1 - page) * viewport.width + 4)
            .round();
        final sampleY = viewport.center.dy.round();
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          final raw = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final offset = (sampleY * image.width + sampleX) * 4;
          expect(raw.buffer.asUint8List(offset, 4), [0, 0, 0, 255]);
          final qaDir = Platform.environment['NAVO_MEDIA_QA_DIR'];
          if (qaDir != null) {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            final file = File('$qaDir/album-swipe-$cancel.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(png!.buffer.asUint8List());
          }
          image.dispose();
        });
        if (cancel) {
          await swipe.moveBy(const Offset(470, 0));
          await tester.pump();
          expect(
            tester.widget<PageView>(find.byType(PageView)).controller!.page,
            lessThan(.5),
          );
          expect(
            decodedPages(),
            2,
            reason: 'Reversing a drag must not release a still-visible image.',
          );
          expect(find.byType(MediaLoadingBackdrop), findsNothing);
          expect(find.byType(ImageFiltered), findsNothing);
        }
        await swipe.up();
        await tester.pumpAndSettle();
        expect(
          decodedPages(),
          1,
          reason: 'The offscreen full-resolution image must be released.',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        for (final ref in refs) {
          TdFileCenter.shared.clearCachedPath(
            ref.id,
            accountSlot: TdClient.shared.activeSlot,
          );
        }
        await tester.runAsync(() => dir!.delete(recursive: true));
      },
    );
  }
}
