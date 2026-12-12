import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chat/shared_video_animation_view.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';
import 'package:navo/tdlib/td_image_loader.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  testWidgets('retained hidden chrome drops shaders and restores its optics', (
    tester,
  ) async {
    Future<void> show(bool visible) => tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: TickerMode(
            enabled: visible,
            child: NavoActionRow(
              children: [
                NavoGlassIconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await show(true);
    await tester.pumpAndSettle();
    final original = tester.widget<glass.AdaptiveLiquidGlassLayer>(
      find.byType(glass.AdaptiveLiquidGlassLayer),
    );
    await show(false);
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsNothing);
    expect(find.byType(glass.GlassIconButton), findsNothing);
    await show(true);
    await tester.pumpAndSettle();
    final restored = tester.widget<glass.AdaptiveLiquidGlassLayer>(
      find.byType(glass.AdaptiveLiquidGlassLayer),
    );
    expect(restored.settings, original.settings);
    expect(restored.quality, original.quality);
    expect(restored.key, original.key);
  });

  for (final format in [
    SharedAnimationFormat.gif,
    SharedAnimationFormat.mpeg4,
    SharedAnimationFormat.webm,
  ]) {
    testWidgets(
      'retained $format view releases ownership while ticker-hidden',
      (tester) async {
        final repository = SharedVideoAnimationRepository.shared;
        repository.clearAll();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        late Directory directory;
        late File file;
        await tester.runAsync(() async {
          directory = await Directory.systemTemp.createTemp(
            'navo-hidden-video-',
          );
          file = File('${directory.path}/animation.media');
          await file.writeAsBytes([71, 73, 70, 56, 57, 97]);
        });
        addTearDown(() async {
          repository.clearAll();
          TdFileCenter.shared.clearAllCachedPaths();
          await directory.delete(recursive: true);
        });
        const id = 712771;
        TdFileCenter.shared.rememberCompletedPath(id, file.path);
        Future<void> show(bool visible) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox.square(
                  dimension: 64,
                  child: TickerMode(
                    enabled: visible,
                    child: SharedVideoAnimationView(
                      file: TdFileRef(id: id),
                      format: format,
                      owner: MediaSessionOwner.decorative,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await show(true);
        for (
          var attempt = 0;
          attempt < 50 && repository.debugSnapshot['placements'] != 1;
          attempt++
        ) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          });
          await tester.pump();
        }
        expect(repository.debugSnapshot['placements'], 1);
        await show(false);
        expect(repository.debugSnapshot['placements'], 0);
        await tester.pump(SharedVideoAnimationRepository.inactiveGrace);
        await tester.pump();
        expect(repository.debugSnapshot['sources'], 0);
        expect(repository.debugSnapshot['workers'], 0);
        await show(true);
        for (
          var attempt = 0;
          attempt < 50 && repository.debugSnapshot['placements'] != 1;
          attempt++
        ) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          });
          await tester.pump();
        }
        expect(repository.debugSnapshot['placements'], 1);
        await tester.pumpWidget(const SizedBox());
        repository.clearAll();
      },
    );
  }
}
